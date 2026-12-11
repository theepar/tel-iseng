package httpx

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"strings"
)

type Proxies []netip.Prefix

func ParseProxies(trustLoopback bool, list string) (Proxies, error) {
	var out Proxies
	if trustLoopback {
		out = append(out, netip.MustParsePrefix("127.0.0.0/8"), netip.MustParsePrefix("::1/128"))
	}
	for entry := range strings.SplitSeq(list, ",") {
		entry = strings.TrimSpace(entry)
		if entry == "" {
			continue
		}
		if prefix, err := netip.ParsePrefix(entry); err == nil {
			out = append(out, prefix.Masked())
			continue
		}
		addr, err := netip.ParseAddr(entry)
		if err != nil || addr.Zone() != "" {
			return nil, fmt.Errorf("bad trusted proxy %q", entry)
		}
		addr = addr.Unmap()
		out = append(out, netip.PrefixFrom(addr, addr.BitLen()))
	}
	return out, nil
}

func (p Proxies) Trusts(addr netip.Addr) bool {
	addr = addr.Unmap()
	for _, prefix := range p {
		if prefix.Contains(addr) {
			return true
		}
	}
	return false
}

func parseIP(raw string) (netip.Addr, bool) {
	addr, err := netip.ParseAddr(strings.TrimSpace(raw))
	if err != nil || addr.Zone() != "" {
		return netip.Addr{}, false
	}
	return addr.Unmap(), true
}

func ClientAddr(r *http.Request, p Proxies) (netip.Addr, bool) {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		host = r.RemoteAddr
	}
	peer, ok := parseIP(host)
	if !ok {
		return netip.Addr{}, false
	}
	if !p.Trusts(peer) {
		return peer, true
	}
	if ip, ok := parseIP(r.Header.Get("CF-Connecting-IP")); ok {
		return ip, true
	}
	hops := strings.Split(strings.Join(r.Header.Values("X-Forwarded-For"), ","), ",")
	for i := len(hops) - 1; i >= 0; i-- {
		ip, ok := parseIP(hops[i])
		if !ok {
			break
		}
		if !p.Trusts(ip) {
			return ip, true
		}
	}
	return peer, true
}

func ClientIP(r *http.Request, p Proxies) string {
	if addr, ok := ClientAddr(r, p); ok {
		return addr.String()
	}
	return r.RemoteAddr
}

func Fingerprint(r *http.Request, p Proxies) string {
	network := r.RemoteAddr
	if addr, ok := ClientAddr(r, p); ok {
		bits := 48
		if addr.Is4() {
			bits = 24
		}
		prefix, _ := addr.Prefix(bits)
		network = prefix.String()
	}
	sum := sha256.Sum256([]byte(strings.Join([]string{
		network,
		r.Header.Get("User-Agent"),
		r.Header.Get("Accept-Language"),
	}, "\x00")))
	return hex.EncodeToString(sum[:16])
}
