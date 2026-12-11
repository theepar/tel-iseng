package routes

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"fmt"
	"strconv"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/chat"
)

// chatDevice plays a phone: identity key, X25519 key and the group keys it holds.
type chatDevice struct {
	id   string
	sign *ecdsa.PrivateKey
	enc  *ecdh.PrivateKey
	keys map[int][]byte
}

type member struct {
	DeviceID string `json:"device_id"`
	PubKey   string `json:"pubkey"`
	EncPub   string `json:"enc_pub"`
	EncSig   string `json:"enc_sig"`
}

type groupView struct {
	ID             string   `json:"id"`
	SecretVersion  int      `json:"secret_version"`
	InvitesEnabled bool     `json:"invites_enabled"`
	Members        []member `json:"members"`
}

func newChatDevice(ts *testServer) *chatDevice {
	k, id := ts.newDevice()
	enc, _ := ecdh.X25519().GenerateKey(rand.Reader)
	return &chatDevice{id: id, sign: k, enc: enc, keys: map[int][]byte{}}
}

func (d *chatDevice) publish(ts *testServer) int {
	pub := d.enc.PublicKey().Bytes()
	digest := sha256.Sum256([]byte(chat.EncKeyString(d.id, pub)))
	sig, _ := ecdsa.SignASN1(rand.Reader, d.sign, digest[:])
	return ts.call("PUT", "/api/devices/me/enc-key", map[string]string{
		"enc_pub": base64.StdEncoding.EncodeToString(pub),
		"sig":     base64.StdEncoding.EncodeToString(sig),
	}, d.sign, nil)
}

// verifiedEncKey checks, like a client must, that the server did not swap keys:
// pubkey hashes to device_id, and enc_sig binds enc_pub to that pubkey.
func verifiedEncKey(t *testing.T, m member) *ecdh.PublicKey {
	t.Helper()
	raw, _ := base64.StdEncoding.DecodeString(m.PubKey)
	pub, err := ecdsa.ParseUncompressedPublicKey(elliptic.P256(), raw)
	if err != nil || auth.DeviceID(pub) != m.DeviceID {
		t.Fatalf("identity key does not match device id %s", m.DeviceID)
	}
	encPub, _ := base64.StdEncoding.DecodeString(m.EncPub)
	sig, _ := base64.StdEncoding.DecodeString(m.EncSig)
	digest := sha256.Sum256([]byte(chat.EncKeyString(m.DeviceID, encPub)))
	if !ecdsa.VerifyASN1(pub, digest[:], sig) {
		t.Fatalf("enc key signature invalid for %s", m.DeviceID)
	}
	k, err := ecdh.X25519().NewPublicKey(encPub)
	if err != nil {
		t.Fatal(err)
	}
	return k
}

func kek(t *testing.T, priv *ecdh.PrivateKey, peer *ecdh.PublicKey, groupID string, epoch int) cipher.AEAD {
	t.Helper()
	shared, err := priv.ECDH(peer)
	if err != nil {
		t.Fatal(err)
	}
	key, _ := hkdf.Key(sha256.New, shared, nil, fmt.Sprintf("tel-iseng-v1 group-key %s %d", groupID, epoch), 32)
	block, _ := aes.NewCipher(key)
	aead, _ := cipher.NewGCM(block)
	return aead
}

func wrap(t *testing.T, from *chatDevice, to member, groupID string, epoch int) chat.WrappedKey {
	aead := kek(t, from.enc, verifiedEncKey(t, to), groupID, epoch)
	nonce := make([]byte, aead.NonceSize())
	rand.Read(nonce)
	out := aead.Seal(nonce, nonce, from.keys[epoch], nil)
	return chat.WrappedKey{Recipient: to.DeviceID, Wrapped: base64.StdEncoding.EncodeToString(out)}
}

func (d *chatDevice) unwrap(t *testing.T, env chat.Envelope, sender member, groupID string) {
	t.Helper()
	raw, _ := base64.StdEncoding.DecodeString(env.Wrapped)
	aead := kek(t, d.enc, verifiedEncKey(t, sender), groupID, env.Epoch)
	key, err := aead.Open(nil, raw[:aead.NonceSize()], raw[aead.NonceSize():], nil)
	if err != nil {
		t.Fatalf("unwrap epoch %d: %v", env.Epoch, err)
	}
	d.keys[env.Epoch] = key
}

func msgAEAD(key []byte) cipher.AEAD {
	block, _ := aes.NewCipher(key)
	aead, _ := cipher.NewGCM(block)
	return aead
}

func msgAAD(groupID string, epoch int, sender, clientID string) []byte {
	return []byte("tel-iseng-v1\nmsg\n" + groupID + "\n" + strconv.Itoa(epoch) + "\n" + sender + "\n" + clientID)
}

func (d *chatDevice) encrypt(groupID string, epoch int, clientID, text string) chat.Post {
	aead := msgAEAD(d.keys[epoch])
	nonce := make([]byte, aead.NonceSize())
	rand.Read(nonce)
	ct := aead.Seal(nil, nonce, []byte(text), msgAAD(groupID, epoch, d.id, clientID))
	return chat.Post{ClientID: clientID, Epoch: epoch, Nonce: base64.StdEncoding.EncodeToString(nonce), Ciphertext: base64.StdEncoding.EncodeToString(ct)}
}

func (d *chatDevice) decrypt(t *testing.T, groupID string, m chat.Message) string {
	t.Helper()
	nonce, _ := base64.StdEncoding.DecodeString(m.Nonce)
	ct, _ := base64.StdEncoding.DecodeString(m.Ciphertext)
	pt, err := msgAEAD(d.keys[m.Epoch]).Open(nil, nonce, ct, msgAAD(groupID, m.Epoch, m.Sender, m.ClientID))
	if err != nil {
		t.Fatalf("decrypt message %d: %v", m.ID, err)
	}
	return string(pt)
}

func TestEncryptedGroupForum(t *testing.T) {
	ts := newTestServer(t, false)
	a, b, c, stranger := newChatDevice(ts), newChatDevice(ts), newChatDevice(ts), newChatDevice(ts)

	var g groupView
	if code := ts.call("POST", "/api/groups", map[string]string{"name": "Keluarga"}, a.sign, &g); code != 201 || !g.InvitesEnabled {
		t.Fatalf("create: %d %+v", code, g)
	}
	base := "/api/groups/" + g.ID
	var inv struct{ Code string }
	ts.call("GET", base+"/invite", nil, a.sign, &inv)
	for _, d := range []*chatDevice{b, c} {
		if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": g.ID, "code": inv.Code}, d.sign, nil); code != 200 {
			t.Fatalf("join: %d", code)
		}
	}

	if code := ts.call("PUT", "/api/devices/me/enc-key", map[string]string{
		"enc_pub": base64.StdEncoding.EncodeToString(a.enc.PublicKey().Bytes()), "sig": "AAAA",
	}, a.sign, nil); code != 400 {
		t.Fatalf("enc key with bad signature: %d", code)
	}
	if code := a.publish(ts); code != 204 {
		t.Fatalf("publish enc key: %d", code)
	}

	members := func(viewer *chatDevice) map[string]member {
		var gv groupView
		ts.call("GET", base, nil, viewer.sign, &gv)
		out := map[string]member{}
		for _, m := range gv.Members {
			out[m.DeviceID] = m
		}
		return out
	}

	a.keys[1] = make([]byte, 32)
	rand.Read(a.keys[1])
	mem := members(a)
	if code := ts.call("POST", base+"/messages", a.encrypt(g.ID, 1, "msg-before-key", "halo"), a.sign, nil); code != 409 {
		t.Fatalf("post before any key: %d", code)
	}
	if code := ts.call("POST", base+"/keys", chat.KeyUpload{Epoch: 1, Envelopes: []chat.WrappedKey{
		{Recipient: b.id, Wrapped: "AAAA"},
	}}, a.sign, nil); code != 409 {
		t.Fatalf("first upload without own copy: %d", code)
	}
	if code := ts.call("POST", base+"/keys", chat.KeyUpload{Epoch: 1, Envelopes: []chat.WrappedKey{wrap(t, a, mem[a.id], g.ID, 1)}}, a.sign, nil); code != 200 {
		t.Fatalf("first upload: %d", code)
	}

	b.publish(ts)
	c.publish(ts)
	b.keys[1] = make([]byte, 32)
	mem = members(b)
	if code := ts.call("POST", base+"/keys", chat.KeyUpload{Epoch: 1, Envelopes: []chat.WrappedKey{wrap(t, b, mem[b.id], g.ID, 1)}}, b.sign, nil); code != 409 {
		t.Fatalf("second key for a taken epoch: %d", code)
	}
	delete(b.keys, 1)

	var st chat.KeyState
	ts.call("GET", base+"/keys", nil, a.sign, &st)
	if st.CurrentEpoch != 1 || len(st.Missing) != 2 {
		t.Fatalf("key state for holder: %+v", st)
	}
	var stored map[string]int
	ts.call("POST", base+"/keys", chat.KeyUpload{Epoch: 1, Envelopes: []chat.WrappedKey{
		wrap(t, a, mem[b.id], g.ID, 1), wrap(t, a, mem[c.id], g.ID, 1),
	}}, a.sign, &stored)
	if stored["stored"] != 2 {
		t.Fatalf("stored = %v", stored)
	}

	for _, d := range []*chatDevice{b, c} {
		var mine chat.KeyState
		ts.call("GET", base+"/keys", nil, d.sign, &mine)
		if len(mine.Envelopes) != 1 || len(mine.Missing) != 0 {
			t.Fatalf("key state for %s: %+v", d.id, mine)
		}
		d.unwrap(t, mine.Envelopes[0], mem[mine.Envelopes[0].Sender], g.ID)
	}

	post := b.encrypt(g.ID, 1, "msg-0001-b", "Kami aman di posko Balai Desa")
	var sent, again chat.Message
	if code := ts.call("POST", base+"/messages", post, b.sign, &sent); code != 201 {
		t.Fatalf("post: %d", code)
	}
	ts.call("POST", base+"/messages", post, b.sign, &again)
	if again.ID != sent.ID {
		t.Fatal("same client_id must not create a second message")
	}

	var list struct{ Messages []chat.Message }
	ts.call("GET", base+"/messages", nil, a.sign, &list)
	if len(list.Messages) != 1 || a.decrypt(t, g.ID, list.Messages[0]) != "Kami aman di posko Balai Desa" {
		t.Fatalf("messages = %+v", list.Messages)
	}
	if code := ts.call("GET", base+"/messages", nil, stranger.sign, nil); code != 404 {
		t.Fatalf("stranger read: %d", code)
	}
	if code := ts.call("POST", base+"/messages", post, stranger.sign, nil); code != 404 {
		t.Fatalf("stranger post: %d", code)
	}

	ts.call("POST", base+"/kick/"+c.id, nil, a.sign, nil)
	var kick struct{ Kicked bool }
	ts.call("POST", base+"/kick/"+c.id, nil, b.sign, &kick)
	if !kick.Kicked {
		t.Fatal("kick did not happen")
	}
	if code := ts.call("GET", base+"/messages", nil, c.sign, nil); code != 404 {
		t.Fatalf("kicked member read: %d", code)
	}
	ts.call("GET", base+"/keys", nil, a.sign, &st)
	if st.CurrentEpoch != 2 {
		t.Fatalf("epoch after kick = %d, want 2", st.CurrentEpoch)
	}
	if code := ts.call("POST", base+"/messages", b.encrypt(g.ID, 1, "msg-0002-b", "x"), b.sign, nil); code != 201 {
		t.Fatalf("old-epoch message from a member still holding that key: %d", code)
	}
	a.keys[2] = make([]byte, 32)
	rand.Read(a.keys[2])
	if code := ts.call("POST", base+"/keys", chat.KeyUpload{Epoch: 2, Envelopes: []chat.WrappedKey{
		wrap(t, a, mem[a.id], g.ID, 2), wrap(t, a, mem[c.id], g.ID, 2),
	}}, a.sign, nil); code != 404 {
		t.Fatalf("wrapping for a kicked member: %d", code)
	}
}

func TestInvitesSwitchOverHTTP(t *testing.T) {
	ts := newTestServer(t, false)
	a, _ := ts.newDevice()
	b, _ := ts.newDevice()
	var g groupView
	ts.call("POST", "/api/groups", map[string]string{"name": "Keluarga"}, a, &g)
	var inv struct{ Code string }
	ts.call("GET", "/api/groups/"+g.ID+"/invite", nil, a, &inv)

	if code := ts.call("PUT", "/api/groups/"+g.ID+"/invites", map[string]bool{"enabled": false}, a, nil); code != 200 {
		t.Fatalf("switch off: %d", code)
	}
	var e struct{ Error string }
	if code := ts.call("GET", "/api/groups/"+g.ID+"/invite", nil, a, &e); code != 403 || e.Error != "invites_disabled" {
		t.Fatalf("invite while off: %d %q", code, e.Error)
	}
	if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": g.ID, "code": inv.Code}, b, &e); code != 403 || e.Error != "invites_disabled" {
		t.Fatalf("join while off: %d %q", code, e.Error)
	}
	if code := ts.call("PUT", "/api/groups/"+g.ID+"/invites", map[string]any{}, a, nil); code != 400 {
		t.Fatalf("missing enabled: %d", code)
	}
}
