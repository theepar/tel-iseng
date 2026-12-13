package id.teliseng.tel_iseng

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.wifi.WifiManager
import android.net.wifi.WpsInfo
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pDevice
import android.net.wifi.p2p.WifiP2pInfo
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.os.SystemClock
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

@SuppressLint("MissingPermission")
internal class NearbyChatBridge(private val activity: MainActivity) : EventChannel.StreamHandler {
    private val btManager get() = activity.getSystemService(BluetoothManager::class.java)
    private val adapter get() = btManager?.adapter
    private val wifiManager get() = activity.applicationContext.getSystemService(WifiManager::class.java)
    private val p2pManager get() = activity.getSystemService(WifiP2pManager::class.java)

    private val main = Handler(Looper.getMainLooper())
    private val links = Executors.newSingleThreadExecutor()
    private val outgoing = Executors.newSingleThreadExecutor()
    private val lock = Any()

    private var generation = 0L
    private var receiver: BluetoothServerSocket? = null
    private var socket: BluetoothSocket? = null
    private var tcpServer: ServerSocket? = null
    private var tcpSocket: Socket? = null
    private var bleGatt: BluetoothGatt? = null
    private var bleServer: BluetoothGattServer? = null
    private var bleServerPeer: BluetoothDevice? = null
    private var bleWriteChar: BluetoothGattCharacteristic? = null
    private var bleNotifyChar: BluetoothGattCharacteristic? = null
    private var bleMtu = 20
    private var connectedMode: String? = null
    private var connected = false

    private val blePeers = ConcurrentHashMap<String, BlePeer>()
    private val wifiPeers = ConcurrentHashMap<String, WifiPeer>()
    private var scanning = false
    private var p2pChannel: WifiP2pManager.Channel? = null
    private var p2pReceiverRegistered = false
    private var pendingWifiAddress: String? = null
    private var pendingWifiSession = 0L
    private var pendingWifiListen = false

    private var events: EventChannel.EventSink? = null
    private var permission: MethodChannel.Result? = null
    private var methods: MethodChannel? = null
    private var stream: EventChannel? = null

    private data class BlePeer(val device: BluetoothDevice, val name: String, val rssi: Int)
    private data class WifiPeer(val device: WifiP2pDevice, val name: String)

    private val bleRxBuffer = ByteArrayOutputStream()

    fun attach(messenger: BinaryMessenger) {
        initWifiP2p()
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
                        "wifiSettings" -> {
                            activity.startActivity(Intent(Settings.ACTION_WIFI_SETTINGS))
                            result.success(null)
                        }
                        "scan" -> {
                            val active = call.argument<Boolean>("enabled") ?: true
                            if (active) startDiscovery() else stopDiscovery()
                            result.success(scanning)
                        }
                        "listen", "connect" -> {
                            val id = call.argument<String>("id").orEmpty()
                            val isListen = call.method == "listen"
                            when {
                                id.startsWith("ble:") -> {
                                    val peer = blePeers[id.removePrefix("ble:")]?.device
                                    if (peer == null && !isListen) {
                                        result.error("peer_unavailable", null, null)
                                    } else {
                                        openBle(peer, isListen)
                                        result.success(null)
                                    }
                                }
                                id.startsWith("wifi:") -> {
                                    val addr = id.removePrefix("wifi:")
                                    val peer = wifiPeers[addr]?.device
                                    if (peer == null && !isListen) {
                                        result.error("peer_unavailable", null, null)
                                    } else {
                                        openWifiDirect(addr, peer, isListen)
                                        result.success(null)
                                    }
                                }
                                else -> {
                                    val peer = paired().firstOrNull { it.address == id }
                                    if (peer == null) {
                                        result.error("peer_unavailable", null, null)
                                    } else {
                                        openClassic(peer, isListen)
                                        result.success(null)
                                    }
                                }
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
                    result.error("nearby_unavailable", e.message, null)
                }
            }
        }
        stream = EventChannel(messenger, "tel_iseng/nearby_chat_events").apply {
            setStreamHandler(this@NearbyChatBridge)
        }
    }

    private fun requiredPermissions(): Array<String> {
        val perms = mutableListOf(Manifest.permission.ACCESS_FINE_LOCATION)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            perms += Manifest.permission.BLUETOOTH_CONNECT
            perms += Manifest.permission.BLUETOOTH_SCAN
            perms += Manifest.permission.BLUETOOTH_ADVERTISE
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            perms += Manifest.permission.NEARBY_WIFI_DEVICES
        }
        return perms.toTypedArray()
    }

    private fun hasPerm(perm: String) =
        activity.checkSelfPermission(perm) == PackageManager.PERMISSION_GRANTED

    private fun allowedBt() = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        hasPerm(Manifest.permission.BLUETOOTH_CONNECT)

    private fun allowedBleScan() = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        (hasPerm(Manifest.permission.BLUETOOTH_SCAN) && hasPerm(Manifest.permission.BLUETOOTH_CONNECT))

    private fun allowedWifiDirect() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        hasPerm(Manifest.permission.NEARBY_WIFI_DEVICES)
    } else {
        hasPerm(Manifest.permission.ACCESS_FINE_LOCATION)
    }

    private fun allowed() = allowedBt() || allowedWifiDirect()

    private fun paired(): Set<BluetoothDevice> = if (allowedBt() && adapter?.isEnabled == true) {
        adapter?.bondedDevices.orEmpty()
    } else emptySet()

    private fun buildDeviceList(): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        blePeers.values.sortedByDescending { it.rssi }.forEach { peer ->
            out += mapOf(
                "id" to "ble:${peer.device.address}",
                "name" to peer.name,
                "transport" to "ble",
                "rssi" to peer.rssi
            )
        }
        wifiPeers.values.sortedBy { it.name }.forEach { peer ->
            out += mapOf(
                "id" to "wifi:${peer.device.deviceAddress}",
                "name" to peer.name,
                "transport" to "wifi"
            )
        }
        paired().sortedBy { it.name ?: it.address }.forEach { peer ->
            out += mapOf(
                "id" to peer.address,
                "name" to (peer.name ?: peer.address),
                "transport" to "classic"
            )
        }
        return out
    }

    private fun status() = mapOf(
        "supported" to (adapter != null || p2pManager != null),
        "allowed" to allowed(),
        "enabled" to ((allowedBt() && adapter?.isEnabled == true) || (allowedWifiDirect() && wifiManager?.isWifiEnabled == true)),
        "btSupported" to (adapter != null),
        "btEnabled" to (allowedBt() && adapter?.isEnabled == true),
        "bleSupported" to activity.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE),
        "wifiSupported" to (p2pManager != null && activity.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_DIRECT)),
        "wifiEnabled" to (wifiManager?.isWifiEnabled == true),
        "scanning" to scanning,
        "devices" to buildDeviceList()
    )

    private fun requestPermission(result: MethodChannel.Result) {
        val missing = requiredPermissions().filter { !hasPerm(it) }
        if (missing.isEmpty()) {
            result.success(true)
        } else if (permission == null) {
            permission = result
            activity.requestPermissions(missing.toTypedArray(), permissionRequest)
        } else {
            result.error("permission_pending", null, null)
        }
    }

    fun permissionResult(code: Int) {
        if (code != permissionRequest) return
        permission?.success(allowed())
        permission = null
    }

    private fun emitDevices() {
        main.post {
            events?.success(mapOf("type" to "devices", "devices" to buildDeviceList()))
        }
    }

    private val bleScanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val dev = result.device ?: return
            val label = result.scanRecord?.deviceName ?: dev.name ?: dev.address
            blePeers[dev.address] = BlePeer(dev, label, result.rssi)
            emitDevices()
        }
    }

    private val bleAdvertiseCallback = object : AdvertiseCallback() {}

    private fun startDiscovery() {
        scanning = true
        if (allowedBleScan() && adapter?.isEnabled == true) {
            val scanner = adapter?.bluetoothLeScanner
            val filter = ScanFilter.Builder().setServiceUuid(ParcelUuid(bleServiceId)).build()
            val settings = ScanSettings.Builder()
                .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
                .build()
            runCatching { scanner?.startScan(listOf(filter), settings, bleScanCallback) }

            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || hasPerm(Manifest.permission.BLUETOOTH_ADVERTISE)) {
                val adv = adapter?.bluetoothLeAdvertiser
                val advSettings = AdvertiseSettings.Builder()
                    .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
                    .setConnectable(true)
                    .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
                    .build()
                val advData = AdvertiseData.Builder()
                    .setIncludeDeviceName(true)
                    .addServiceUuid(ParcelUuid(bleServiceId))
                    .build()
                runCatching { adv?.startAdvertising(advSettings, advData, bleAdvertiseCallback) }
            }
        }
        if (allowedWifiDirect() && wifiManager?.isWifiEnabled == true) {
            p2pChannel?.let { ch ->
                p2pManager?.discoverPeers(ch, object : WifiP2pManager.ActionListener {
                    override fun onSuccess() {}
                    override fun onFailure(reason: Int) {}
                })
            }
        }
        main.postDelayed({ if (scanning) stopDiscovery() }, scanDurationMs)
    }

    private fun stopDiscovery() {
        if (!scanning) return
        scanning = false
        if (allowedBleScan()) {
            runCatching { adapter?.bluetoothLeScanner?.stopScan(bleScanCallback) }
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || hasPerm(Manifest.permission.BLUETOOTH_ADVERTISE)) {
            runCatching { adapter?.bluetoothLeAdvertiser?.stopAdvertising(bleAdvertiseCallback) }
        }
        if (allowedWifiDirect()) {
            p2pChannel?.let { runCatching { p2pManager?.stopPeerDiscovery(it, null) } }
        }
        main.post {
            events?.success(mapOf("type" to "scan_stopped"))
        }
    }

    private val p2pReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val ch = p2pChannel ?: return
            when (intent.action) {
                WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION -> if (allowedWifiDirect()) {
                    p2pManager?.requestPeers(ch) { peers ->
                        wifiPeers.clear()
                        peers.deviceList.forEach { dev ->
                            wifiPeers[dev.deviceAddress] = WifiPeer(
                                dev,
                                dev.deviceName.ifBlank { dev.deviceAddress }
                            )
                        }
                        emitDevices()
                    }
                }
                WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION -> {
                    p2pManager?.requestConnectionInfo(ch) { info ->
                        onWifiConnectionInfo(info)
                    }
                }
            }
        }
    }

    private fun initWifiP2p() {
        val mgr = p2pManager ?: return
        p2pChannel = mgr.initialize(activity, Looper.getMainLooper(), null)
        if (!p2pReceiverRegistered) {
            val filter = IntentFilter().apply {
                addAction(WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION)
                addAction(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                activity.registerReceiver(p2pReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                activity.registerReceiver(p2pReceiver, filter)
            }
            p2pReceiverRegistered = true
        }
    }

    private fun onWifiConnectionInfo(info: WifiP2pInfo) {
        val session = pendingWifiSession
        if (session == 0L || !isCurrent(session) || !info.groupFormed) return
        val host = info.groupOwnerAddress?.hostAddress ?: return
        val isOwner = info.isGroupOwner || pendingWifiListen
        pendingWifiSession = 0L
        links.execute {
            runTcpSession(session, isOwner, host)
        }
    }

    private fun openWifiDirect(addr: String, peer: WifiP2pDevice?, listen: Boolean) {
        val session = reset()
        val mgr = p2pManager ?: throw IOException("Wi-Fi Direct unavailable")
        val ch = p2pChannel ?: throw IOException("Wi-Fi Direct channel unavailable")
        pendingWifiSession = session
        pendingWifiAddress = addr
        pendingWifiListen = listen

        if (listen) {
            publish(session, "listening")
            mgr.createGroup(ch, object : WifiP2pManager.ActionListener {
                override fun onSuccess() {}
                override fun onFailure(reason: Int) {
                    links.execute { runTcpSession(session, true, "0.0.0.0") }
                }
            })
            return
        }

        val target = peer ?: throw IOException("Peer unavailable")
        val config = WifiP2pConfig().apply {
            deviceAddress = target.deviceAddress
            wps.setup = WpsInfo.PBC
        }
        mgr.connect(ch, config, object : WifiP2pManager.ActionListener {
            override fun onSuccess() {}
            override fun onFailure(reason: Int) {
                finish(session)
            }
        })
    }

    private fun runTcpSession(session: Long, isServer: Boolean, host: String) {
        try {
            val conn = if (isServer) {
                val srv = ServerSocket(wifiPort).apply { soTimeout = listenMs.toInt() }
                synchronized(lock) {
                    if (generation != session) {
                        srv.close()
                        return
                    }
                    tcpServer = srv
                }
                srv.accept()
            } else {
                val cli = Socket()
                cli.connect(InetSocketAddress(host, wifiPort), 12_000)
                cli
            }
            synchronized(lock) {
                if (generation != session) {
                    conn.close()
                    return
                }
                tcpSocket = conn
                connectedMode = "wifi"
                connected = true
            }
            publish(session, "connected")
            val input = DataInputStream(conn.getInputStream())
            while (isCurrent(session)) {
                val size = input.readUnsignedShort()
                if (size !in 1..maxBytes) throw IOException("Invalid message size")
                val bytes = ByteArray(size)
                input.readFully(bytes)
                publish(session, "message", bytes.toString(Charsets.UTF_8))
            }
        } catch (_: Exception) {
            finish(session)
        }
    }

    private fun openBle(peer: BluetoothDevice?, listen: Boolean) {
        val session = reset()
        if (listen) {
            ensureBleGattServer(session)
            startDiscovery()
            publish(session, "listening")
            return
        }
        val target = peer ?: throw IOException("BLE peer unavailable")
        bleMtu = 20
        val gatt = target.connectGatt(activity, false, object : BluetoothGattCallback() {
            override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
                if (!isCurrent(session)) {
                    g.close()
                    return
                }
                if (newState == BluetoothProfile.STATE_CONNECTED) {
                    g.requestMtu(247)
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                    finish(session)
                }
            }

            override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) {
                if (status == BluetoothGatt.GATT_SUCCESS) bleMtu = mtu
                g.discoverServices()
            }

            override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
                if (!isCurrent(session) || status != BluetoothGatt.GATT_SUCCESS) {
                    finish(session)
                    return
                }
                val svc = g.getService(bleServiceId)
                val rx = svc?.getCharacteristic(bleCharId)
                if (rx == null) {
                    finish(session)
                    return
                }
                g.setCharacteristicNotification(rx, true)
                rx.getDescriptor(cccdId)?.let { desc ->
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        g.writeDescriptor(desc, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)
                    } else {
                        @Suppress("DEPRECATION")
                        desc.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                        @Suppress("DEPRECATION")
                        g.writeDescriptor(desc)
                    }
                }
                synchronized(lock) {
                    bleGatt = g
                    bleWriteChar = rx
                    connectedMode = "ble"
                    connected = true
                }
                publish(session, "connected")
            }

            @Deprecated("Deprecated in Java")
            override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) {
                @Suppress("DEPRECATION")
                handleBlePacket(session, c.value ?: return)
            }

            override fun onCharacteristicChanged(
                g: BluetoothGatt,
                c: BluetoothGattCharacteristic,
                value: ByteArray
            ) {
                handleBlePacket(session, value)
            }
        }, BluetoothDevice.TRANSPORT_LE)
        synchronized(lock) { bleGatt = gatt }
    }

    private fun ensureBleGattServer(session: Long) {
        val mgr = btManager ?: return
        val srv = mgr.openGattServer(activity, object : BluetoothGattServerCallback() {
            override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
                if (!isCurrent(session)) return
                if (newState == BluetoothProfile.STATE_CONNECTED) {
                    synchronized(lock) {
                        bleServerPeer = device
                        connectedMode = "ble"
                        connected = true
                    }
                    publish(session, "connected")
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED && device.address == bleServerPeer?.address) {
                    finish(session)
                }
            }

            override fun onCharacteristicWriteRequest(
                device: BluetoothDevice,
                requestId: Int,
                characteristic: BluetoothGattCharacteristic,
                preparedWrite: Boolean,
                responseNeeded: Boolean,
                offset: Int,
                value: ByteArray
            ) {
                if (responseNeeded) {
                    bleServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, null)
                }
                handleBlePacket(session, value)
            }

            override fun onDescriptorWriteRequest(
                device: BluetoothDevice,
                requestId: Int,
                descriptor: BluetoothGattDescriptor,
                preparedWrite: Boolean,
                responseNeeded: Boolean,
                offset: Int,
                value: ByteArray
            ) {
                if (responseNeeded) {
                    bleServer?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, null)
                }
            }
        })
        val ch = BluetoothGattCharacteristic(
            bleCharId,
            BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            BluetoothGattCharacteristic.PERMISSION_WRITE
        )
        ch.addDescriptor(
            BluetoothGattDescriptor(cccdId, BluetoothGattDescriptor.PERMISSION_WRITE)
        )
        val svc = BluetoothGattService(bleServiceId, BluetoothGattService.SERVICE_TYPE_PRIMARY)
        svc.addCharacteristic(ch)
        srv?.addService(svc)
        synchronized(lock) {
            bleServer = srv
            bleNotifyChar = ch
        }
    }

    private fun handleBlePacket(session: Long, packet: ByteArray) {
        if (!isCurrent(session) || packet.isEmpty()) return
        synchronized(bleRxBuffer) {
            val endMarker = packet[0] == 1.toByte()
            bleRxBuffer.write(packet, 1, packet.size - 1)
            if (endMarker) {
                val msg = bleRxBuffer.toByteArray().toString(Charsets.UTF_8)
                bleRxBuffer.reset()
                if (msg.isNotEmpty()) publish(session, "message", msg)
            }
        }
    }

    private fun reset(): Long = synchronized(lock) {
        generation++
        connected = false
        connectedMode = null
        pendingWifiSession = 0L
        pendingWifiAddress = null
        bleRxBuffer.reset()
        runCatching { receiver?.close() }
        runCatching { socket?.close() }
        runCatching { tcpServer?.close() }
        runCatching { tcpSocket?.close() }
        runCatching { bleGatt?.disconnect(); bleGatt?.close() }
        runCatching { bleServer?.close() }
        p2pChannel?.let { runCatching { p2pManager?.removeGroup(it, null) } }
        receiver = null
        socket = null
        tcpServer = null
        tcpSocket = null
        bleGatt = null
        bleServer = null
        bleServerPeer = null
        bleWriteChar = null
        bleNotifyChar = null
        generation
    }

    private fun isCurrent(session: Long) = synchronized(lock) { generation == session }

    private fun openClassic(peer: BluetoothDevice, listen: Boolean) {
        val session = reset()
        links.execute {
            if (!isCurrent(session)) return@execute
            try {
                val link = if (listen) acceptClassic(peer, session) else connectClassic(peer, session)
                if (link == null) return@execute
                synchronized(lock) {
                    if (generation != session) {
                        link.close()
                        return@execute
                    }
                    socket = link
                    connectedMode = "classic"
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
            } catch (_: Exception) {
                finish(session)
            }
        }
    }

    private fun acceptClassic(peer: BluetoothDevice, session: Long): BluetoothSocket? {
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

    private fun connectClassic(peer: BluetoothDevice, session: Long): BluetoothSocket? {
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
        val (session, mode) = synchronized(lock) { generation to (connectedMode.takeIf { connected }) }
        if (mode == null) {
            result.error("not_connected", null, null)
            return
        }
        outgoing.execute {
            try {
                when (mode) {
                    "classic" -> {
                        val link = synchronized(lock) { socket } ?: throw IOException("No socket")
                        val output = DataOutputStream(link.outputStream)
                        output.writeShort(bytes.size)
                        output.write(bytes)
                        output.flush()
                    }
                    "wifi" -> {
                        val link = synchronized(lock) { tcpSocket } ?: throw IOException("No TCP socket")
                        val output = DataOutputStream(link.getOutputStream())
                        output.writeShort(bytes.size)
                        output.write(bytes)
                        output.flush()
                    }
                    "ble" -> sendBleChunks(bytes)
                }
                main.post { result.success(null) }
            } catch (_: Exception) {
                main.post { result.error("send_failed", null, null) }
                finish(session)
            }
        }
    }

    private fun sendBleChunks(bytes: ByteArray) {
        val chunkLimit = maxOf(16, bleMtu - 4)
        var offset = 0
        while (offset < bytes.size) {
            val end = minOf(bytes.size, offset + chunkLimit)
            val isLast = end >= bytes.size
            val frame = ByteArray(1 + (end - offset))
            frame[0] = if (isLast) 1 else 0
            System.arraycopy(bytes, offset, frame, 1, end - offset)
            val gatt = synchronized(lock) { bleGatt }
            val wChar = synchronized(lock) { bleWriteChar }
            val srv = synchronized(lock) { bleServer }
            val peer = synchronized(lock) { bleServerPeer }
            val nChar = synchronized(lock) { bleNotifyChar }
            if (gatt != null && wChar != null) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    gatt.writeCharacteristic(wChar, frame, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT)
                } else {
                    @Suppress("DEPRECATION")
                    wChar.value = frame
                    @Suppress("DEPRECATION")
                    gatt.writeCharacteristic(wChar)
                }
            } else if (srv != null && peer != null && nChar != null) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    srv.notifyCharacteristicChanged(peer, nChar, false, frame)
                } else {
                    @Suppress("DEPRECATION")
                    nChar.value = frame
                    @Suppress("DEPRECATION")
                    srv.notifyCharacteristicChanged(peer, nChar, false)
                }
            } else {
                throw IOException("BLE link missing")
            }
            offset = end
            if (!isLast) Thread.sleep(24)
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
        stopDiscovery()
        reset()
    }

    fun detach() {
        onCancel(null)
        if (p2pReceiverRegistered) {
            runCatching { activity.unregisterReceiver(p2pReceiver) }
            p2pReceiverRegistered = false
        }
        permission?.success(false)
        permission = null
        methods?.setMethodCallHandler(null)
        stream?.setStreamHandler(null)
        links.shutdownNow()
        outgoing.shutdownNow()
    }

    private companion object {
        val serviceId: UUID = UUID.fromString("f94aa61d-94c1-4a34-a0f4-953465493a38")
        val bleServiceId: UUID = UUID.fromString("f94aa61e-94c1-4a34-a0f4-953465493a38")
        val bleCharId: UUID = UUID.fromString("f94aa61f-94c1-4a34-a0f4-953465493a38")
        val cccdId: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        const val wifiPort = 8988
        const val scanDurationMs = 15_000L
        const val listenMs = 120_000L
        const val maxBytes = 2048
        const val permissionRequest = 8031
    }
}
