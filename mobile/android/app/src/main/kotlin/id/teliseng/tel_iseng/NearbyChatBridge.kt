package id.teliseng.tel_iseng

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

@SuppressLint("MissingPermission")
internal class NearbyChatBridge(private val activity: MainActivity) : EventChannel.StreamHandler {
    private val adapter get() = activity.getSystemService(BluetoothManager::class.java)?.adapter
    private val main = Handler(Looper.getMainLooper())
    private val links = Executors.newSingleThreadExecutor()
    private val outgoing = Executors.newSingleThreadExecutor()
    private val lock = Any()
    private var generation = 0L
    private var receiver: BluetoothServerSocket? = null
    private var socket: BluetoothSocket? = null
    private var connected = false
    private var events: EventChannel.EventSink? = null
    private var permission: MethodChannel.Result? = null
    private var methods: MethodChannel? = null
    private var stream: EventChannel? = null

    fun attach(messenger: BinaryMessenger) {
        methods = MethodChannel(messenger, "tel_iseng/nearby_chat").apply {
            setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "status" -> result.success(status())
                        "permission" -> requestPermission(result)
                        "settings" -> {
                            activity.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                            result.success(null)
                        }
                        "listen", "connect" -> {
                            val peer = paired().firstOrNull { it.address == call.argument<String>("id") }
                            if (peer == null) {
                                result.error("peer_unavailable", null, null)
                            } else {
                                open(peer, call.method == "listen")
                                result.success(null)
                            }
                        }
                        "send" -> send(call.argument<String>("text").orEmpty(), result)
                        "disconnect" -> {
                            reset()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("bluetooth_unavailable", null, null)
                }
            }
        }
        stream = EventChannel(messenger, "tel_iseng/nearby_chat_events").apply {
            setStreamHandler(this@NearbyChatBridge)
        }
    }

    private fun allowed() = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        activity.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    private fun paired(): Set<BluetoothDevice> = if (allowed() && adapter?.isEnabled == true) {
        adapter?.bondedDevices.orEmpty()
    } else emptySet()

    private fun status() = mapOf(
        "supported" to (adapter != null),
        "allowed" to allowed(),
        "enabled" to (allowed() && adapter?.isEnabled == true),
        "devices" to paired().sortedBy { it.name ?: it.address }.map {
            mapOf("id" to it.address, "name" to (it.name ?: it.address))
        }
    )

    private fun requestPermission(result: MethodChannel.Result) {
        if (allowed()) {
            result.success(true)
        } else if (permission == null) {
            permission = result
            activity.requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), permissionRequest)
        } else {
            result.error("permission_pending", null, null)
        }
    }

    fun permissionResult(code: Int) {
        if (code != permissionRequest) return
        permission?.success(allowed())
        permission = null
    }

    private fun reset(): Long = synchronized(lock) {
        generation++
        connected = false
        runCatching { receiver?.close() }
        runCatching { socket?.close() }
        receiver = null
        socket = null
        generation
    }

    private fun isCurrent(session: Long) = synchronized(lock) { generation == session }

    private fun open(peer: BluetoothDevice, listen: Boolean) {
        val session = reset()
        links.execute {
            if (!isCurrent(session)) return@execute
            try {
                val link = if (listen) accept(peer, session) else connect(peer, session)
                if (link == null) return@execute
                synchronized(lock) {
                    if (generation != session) {
                        link.close()
                        return@execute
                    }
                    socket = link
                    connected = true
                }
                publish(session, "connected")
                val input = DataInputStream(link.inputStream)
                while (isCurrent(session)) {
                    val size = input.readUnsignedShort()
                    if (size !in 1..maxBytes) throw IOException("Invalid message size")
                    val bytes = ByteArray(size)
                    input.readFully(bytes)
                    publish(session, "message", bytes.toString(Charsets.UTF_8))
                }
            } catch (e: Exception) {
                finish(session)
            }
        }
    }

    private fun accept(peer: BluetoothDevice, session: Long): BluetoothSocket? {
        val server = adapter?.listenUsingRfcommWithServiceRecord("SIAGA Chat", serviceId)
            ?: throw IOException("Bluetooth unavailable")
        server.use {
            synchronized(lock) {
                if (generation != session) return null
                receiver = server
            }
            publish(session, "listening")
            val deadline = SystemClock.elapsedRealtime() + listenMs
            while (isCurrent(session)) {
                val remaining = deadline - SystemClock.elapsedRealtime()
                if (remaining <= 0) throw IOException("Bluetooth wait expired")
                val link = server.accept(remaining.toInt())
                if (link.remoteDevice.address == peer.address) return link
                link.close()
            }
        }
        return null
    }

    private fun connect(peer: BluetoothDevice, session: Long): BluetoothSocket? {
        val link = peer.createRfcommSocketToServiceRecord(serviceId)
        synchronized(lock) {
            if (generation != session) {
                link.close()
                return null
            }
            socket = link
        }
        link.connect()
        return link
    }

    private fun send(text: String, result: MethodChannel.Result) {
        val bytes = text.toByteArray(Charsets.UTF_8)
        if (bytes.size !in 1..maxBytes) {
            result.error("invalid_message", null, null)
            return
        }
        val (session, link) = synchronized(lock) { generation to socket.takeIf { connected } }
        if (link == null) {
            result.error("not_connected", null, null)
            return
        }
        outgoing.execute {
            try {
                val output = DataOutputStream(link.outputStream)
                output.writeShort(bytes.size)
                output.write(bytes)
                output.flush()
                main.post { result.success(null) }
            } catch (e: IOException) {
                main.post { result.error("send_failed", null, null) }
                finish(session)
            }
        }
    }

    private fun publish(session: Long, type: String, text: String? = null) {
        main.post {
            if (isCurrent(session)) events?.success(mapOf("type" to type, "text" to text))
        }
    }

    private fun finish(session: Long) {
        main.post {
            if (!isCurrent(session)) return@post
            reset()
            events?.success(mapOf("type" to "disconnected"))
        }
    }

    override fun onListen(arguments: Any?, listener: EventChannel.EventSink?) {
        events = listener
    }

    override fun onCancel(arguments: Any?) {
        events = null
        reset()
    }

    fun detach() {
        onCancel(null)
        permission?.success(false)
        permission = null
        methods?.setMethodCallHandler(null)
        stream?.setStreamHandler(null)
        links.shutdownNow()
        outgoing.shutdownNow()
    }

    private companion object {
        val serviceId: UUID = UUID.fromString("f94aa61d-94c1-4a34-a0f4-953465493a38")
        const val listenMs = 120_000L
        const val maxBytes = 2048
        const val permissionRequest = 8031
    }
}
