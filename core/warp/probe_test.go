package main

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strings"
	"testing"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"
)

func TestProfileAndValidation(t *testing.T) {
	first := base64.StdEncoding.EncodeToString([]byte(strings.Repeat("a", 32)))
	second := base64.StdEncoding.EncodeToString([]byte(strings.Repeat("b", 32)))
	a, err := validateAccount(account{PrivateKey: first, PeerKey: second})
	if err != nil {
		t.Fatal(err)
	}
	endpoint, err := allowedEndpoint("188.114.98.58:2408")
	if err != nil {
		t.Fatal(err)
	}
	want := "[Interface]\nAddress = 172.16.0.2/32\nPrivateKey = " + first +
		"\nDNS = 1.1.1.1, 1.0.0.1\nJc = 6\nJmin = 10\nJmax = 50\nI1 = " + firstPacket +
		"\n\n[Peer]\nPublicKey = " + second +
		"\nEndpoint = 188.114.98.58:2408\nAllowedIPs = 0.0.0.0/0\nPersistentKeepalive = 25\n"
	if got := renderProfile(a, endpoint, defaultAWGSettings()); got != want {
		t.Fatal("profile differs from the native IPv4 AWG fixture")
	}
	if _, err := allowedEndpoint("127.0.0.1:2408"); err == nil {
		t.Fatal("unlisted address passed validation")
	}
	if _, err := allowedEndpoint("188.114.98.58:443"); err == nil {
		t.Fatal("unlisted port passed validation")
	}
	if _, err := validateAccount(account{PrivateKey: first + "\nJc = 99", PeerKey: second}); err == nil {
		t.Fatal("invalid private key passed validation")
	}
}

func TestMetadataValidation(t *testing.T) {
	fixture := `{"country":"DE","colo":{"iata":"FRA","city":"Frankfurt","cca2":"DE"}}`
	got, err := parseMetadata(200, strings.NewReader(fixture))
	if err != nil || got.Exit != "DE" || got.Colo != "FRA" || got.ColoISO != "DE" {
		t.Fatalf("unexpected metadata: %+v, %v", got, err)
	}
	for _, invalid := range []struct {
		code int
		body string
	}{{403, fixture}, {200, "{}"}, {200, strings.Repeat(" ", 4097)}} {
		if _, err := parseMetadata(invalid.code, strings.NewReader(invalid.body)); err == nil {
			t.Fatalf("invalid response passed validation (status %d, size %d)", invalid.code, len(invalid.body))
		}
	}
}

func TestRegistrationFixture(t *testing.T) {
	peer := base64.StdEncoding.EncodeToString([]byte(strings.Repeat("p", 32)))
	calls := make(chan string, 2)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls <- r.Method + " " + r.URL.Path
		if r.Method == http.MethodPost {
			var data map[string]string
			if json.NewDecoder(r.Body).Decode(&data) != nil || len(data) != 1 || data["key"] == "" {
				t.Error("POST did not send just a public key")
			}
			fmt.Fprintf(w, `{"id":"fixture","token":"fixture-token","config":{"peers":[{"public_key":%q}],"interface":{"addresses":{"v4":"172.16.0.2"}}}}`, peer)
			return
		}
		var data map[string]bool
		if r.Header.Get("Authorization") != "Bearer fixture-token" || json.NewDecoder(r.Body).Decode(&data) != nil || !data["warp_enabled"] {
			t.Error("PATCH did not authenticate and enable WARP")
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	defer server.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	a, err := registerAccount(ctx, server.Client(), server.URL+"/reg")
	if err != nil || a.PeerKey != peer {
		t.Fatalf("registration fixture failed: %v", err)
	}
	if len(calls) != 2 || <-calls != "POST /reg" || <-calls != "PATCH /reg/fixture" {
		t.Fatal("unexpected registration request sequence")
	}
}

func TestUserspaceTunnelLoopback(t *testing.T) {
	clientKey, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	serverKey, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	serverIP := netip.MustParseAddr("10.55.0.1")
	clientIP := netip.MustParseAddr("10.55.0.2")
	server, serverStack := testDevice(t, serverIP)
	serverConf := fmt.Sprintf("private_key=%s\njc=%d\njmin=%d\njmax=%d\ni1=%s\npublic_key=%s\nallowed_ip=%s/32\n",
		hex.EncodeToString(serverKey.Bytes()), junkCount, junkMin, junkMax, firstPacket,
		hex.EncodeToString(clientKey.PublicKey().Bytes()), clientIP)
	if err := server.IpcSet(serverConf); err != nil {
		t.Fatal(err)
	}
	if err := server.Up(); err != nil {
		t.Fatal(err)
	}
	ipc, err := server.IpcGet()
	if err != nil {
		t.Fatal(err)
	}
	var remote netip.AddrPort
	for line := range strings.SplitSeq(ipc, "\n") {
		if port, ok := strings.CutPrefix(line, "listen_port="); ok {
			remote, err = netip.ParseAddrPort("127.0.0.1:" + port)
			if err != nil {
				t.Fatal(err)
			}
			break
		}
	}
	if !remote.IsValid() || remote.Port() == 0 {
		t.Fatal("server did not open a loopback-addressable port")
	}
	listener, err := serverStack.ListenTCPAddrPort(netip.AddrPortFrom(serverIP, 8080))
	if err != nil {
		t.Fatal(err)
	}
	httpServer := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprint(w, "in-tunnel fixture")
	})}
	defer httpServer.Close()
	go httpServer.Serve(listener)

	client, clientStack := testDevice(t, clientIP)
	a := account{
		PrivateKey: base64.StdEncoding.EncodeToString(clientKey.Bytes()),
		PeerKey:    base64.StdEncoding.EncodeToString(serverKey.PublicKey().Bytes()),
		IPv4:       clientIP.String(),
	}
	if err := client.IpcSet(tunnelConfig(a, remote, defaultAWGSettings())); err != nil {
		t.Fatal(err)
	}
	if err := client.Up(); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if !waitHandshake(ctx, client) {
		t.Fatal("loopback AWG handshake failed")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, "http://10.55.0.1:8080/", nil)
	if err != nil {
		t.Fatal(err)
	}
	transport := &http.Transport{DialContext: clientStack.DialContext, DisableKeepAlives: true}
	resp, err := (&http.Client{Transport: transport}).Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil || resp.StatusCode != 200 || string(body) != "in-tunnel fixture" {
		t.Fatalf("unexpected in-tunnel response: HTTP %d, %q, %v", resp.StatusCode, body, err)
	}
	metrics, measured := echoBurst(ctx, clientStack, serverIP)
	if !measured || metrics.RTTMS == nil || metrics.LossPct != 0 || metrics.tailLost {
		t.Fatalf("unexpected in-tunnel ICMP measurements: %+v", metrics)
	}

	negativeCtx, stop := context.WithTimeout(context.Background(), 500*time.Millisecond)
	defer stop()
	negative := probe(negativeCtx, a, remote, true)
	if negative.Status != "negative-blocked" || negative.Handshake || negative.Config != "" {
		t.Fatal("negative control did not reject the unregistered key")
	}

	canceledCtx, cancelProbe := context.WithCancel(context.Background())
	cancelProbe()
	if canceled := probe(canceledCtx, a, remote, false); canceled.Status != "canceled" {
		t.Fatalf("canceled probe reported %q", canceled.Status)
	}
}

func testDevice(t *testing.T, ip netip.Addr) (*device.Device, *netstack.Net) {
	t.Helper()
	tun, stack, err := netstack.CreateNetTUN([]netip.Addr{ip}, nil, tunnelMTU)
	if err != nil {
		t.Fatal(err)
	}
	dev := device.NewDevice(tun, conn.NewDefaultBind(), device.NewLogger(device.LogLevelSilent, ""))
	t.Cleanup(dev.Close)
	return dev, stack
}
