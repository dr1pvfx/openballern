package main

import (
	"net/http"
	"net/netip"
	"strings"
)

const (
	defaultRiders = 1024
	defaultPerIP  = 64
)

// Trust exactly one proxy hop. Multiple header lines form a single list.
// The proxy must append the connecting IP or overwrite the entire list.
// Never scan leftwards for an earlier valid-looking address.
func (a *app) source(r *http.Request) string {
	remote, err := netip.ParseAddrPort(r.RemoteAddr)
	if err != nil {
		return "unknown"
	}
	ip := remote.Addr().Unmap()
	if a.trustProxy && ip.IsLoopback() {
		values := r.Header.Values("X-Forwarded-For")
		if len(values) > 0 {
			tail := values[len(values)-1]
			tail = strings.TrimSpace(tail[strings.LastIndexByte(tail, ',')+1:])
			if client, err := netip.ParseAddr(tail); err == nil && client.Zone() == "" {
				ip = client.Unmap()
			}
		}
	}
	// IPv6 privacy addresses rotate within the same network.
	if ip.Is6() && !ip.IsLoopback() {
		return netip.PrefixFrom(ip, 64).Masked().String()
	}
	return ip.String()
}

func (a *app) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Referrer-Policy", "no-referrer")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
	w.Header().Set("X-Frame-Options", "DENY")
	w.Header().Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	// Refuse traversal before ServeMux can normalize or redirect the path.
	if strings.Contains(r.URL.Path, "/.") || strings.ContainsAny(r.URL.Path, "\\\x00") || strings.Contains(r.URL.Path, "//") {
		http.NotFound(w, r)
		return
	}
	if a.origin.Check(r) != nil {
		fail(w, 403, "Cross-origin request rejected")
		return
	}
	// Count pending upgrades too, and release slots on every return path.
	// Long-lived ride handlers never consume the short JSON request budget.
	if r.Method == "GET" && r.URL.Path == "/v1/ride" {
		ip := a.source(r)
		if !a.allow(w, "join:"+ip, 32, 1) {
			return
		}
		a.mu.Lock()
		if a.connections >= a.maxRiders || a.sockets[ip] >= a.maxPerIP {
			a.mu.Unlock()
			w.Header().Set("Retry-After", "15")
			fail(w, 429, "Ride connection limit reached. Try again shortly.")
			return
		}
		a.connections++
		a.sockets[ip]++
		a.mu.Unlock()
		defer func() {
			a.mu.Lock()
			a.connections--
			a.sockets[ip]--
			if a.sockets[ip] == 0 {
				delete(a.sockets, ip)
			}
			a.mu.Unlock()
		}()
	} else if r.URL.Path != "/health" {
		select {
		case a.requests <- struct{}{}:
			defer func() { <-a.requests }()
		default:
			unavailable(w)
			return
		}
	}
	a.ServeMux.ServeHTTP(w, r)
}
