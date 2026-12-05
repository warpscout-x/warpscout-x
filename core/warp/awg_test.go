package main

import (
	"bytes"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"net"
	"net/netip"
	"strings"
	"testing"
	"time"
)

func TestAWGSettingsValidation(t *testing.T) {
	got, err := parseAWGSettings(`{"jc":6,"jmin":10,"jmax":50,"i1Mode":"default","i1":""}`)
	if err != nil || got != defaultAWGSettings() {
		t.Fatal("default settings differ from the original profile", err)
	}
	got, err = parseAWGSettings(`{"jc":128,"jmin":1280,"jmax":1280,"i1Mode":"off"}`)
	if err != nil || got.i1 != "" {
		t.Fatal("No I1 mode did not accept the size boundary", err)
	}
	for _, invalid := range []string{
		`{}`,
		`{"jc":129,"jmin":10,"jmax":50,"i1Mode":"default"}`,
		`{"jc":6,"jmin":50,"jmax":10,"i1Mode":"off"}`,
		`{"jc":6,"jmin":0,"jmax":50,"i1Mode":"off"}`,
		`{"jc":6,"jmin":10,"jmax":1281,"i1Mode":"off"}`,
		`{"jc":6,"jmin":10,"jmax":50,"i1Mode":"unknown"}`,
		`{"jc":6,"jmin":10,"jmax":50,"i1Mode":"custom","i1":"<b 0x01>\njc=99"}`,
	} {
		if _, err := parseAWGSettings(invalid); err == nil {
			t.Errorf("accepted invalid settings %s", invalid)
		}
	}
}

func TestCustomI1(t *testing.T) {
	const known = "<r 2><rc 1><rd 3><t><b 0x01AB>"
	got, err := parseI1(" <r  2>  <rc 1><rd 3><t>\t<b 0x01AB> ")
	if err != nil || got != known {
		t.Fatalf("got %q, %v", got, err)
	}
	if _, err := parseI1("<r 1279><b 0x00>"); err != nil {
		t.Fatal("exact packet size limit rejected", err)
	}
	for _, invalid := range []string{
		"", "<r 0>", "<r -1>", "<r 1281>", "<r 1279><t>", "<r 9999999999>",
		"<b 0x123>", "<b 0xZZ>", "<t extra>", "<r 2", "<unknown 2>", "<r 2>garbage",
		"<r 2>\u0000", "<r 2>\r",
	} {
		if _, err := parseI1(invalid); err == nil {
			t.Errorf("accepted invalid I1 %q", invalid)
		}
	}
}

func TestManualAWGPacketsAndExport(t *testing.T) {
	client, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	server, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	a := account{
		PrivateKey: base64.StdEncoding.EncodeToString(client.Bytes()),
		PeerKey:    base64.StdEncoding.EncodeToString(server.PublicKey().Bytes()),
		IPv4:       "172.16.0.2",
	}
	for _, mode := range []string{"custom", "off"} {
		t.Run(mode, func(t *testing.T) {
			awg, err := parseAWGSettings(fmt.Sprintf(`{"jc":2,"jmin":9,"jmax":9,"i1Mode":%q,"i1":"<b 0x01ab>"}`, mode))
			if err != nil {
				t.Fatal(err)
			}
			listener, err := net.ListenUDP("udp4", net.UDPAddrFromAddrPort(netip.MustParseAddrPort("127.0.0.1:0")))
			if err != nil {
				t.Fatal(err)
			}
			defer listener.Close()
			endpoint := listener.LocalAddr().(*net.UDPAddr).AddrPort()
			dev, _, err := openTunnel(a, endpoint, awg)
			if err != nil {
				t.Fatal(err)
			}
			defer dev.Close()
			if err := listener.SetReadDeadline(time.Now().Add(2 * time.Second)); err != nil {
				t.Fatal(err)
			}
			var packet [1500]byte
			read := func() []byte {
				t.Helper()
				n, _, err := listener.ReadFromUDPAddrPort(packet[:])
				if err != nil {
					t.Fatal(err)
				}
				return packet[:n]
			}
			config := renderProfile(a, endpoint, awg)
			if mode == "custom" {
				if !bytes.Equal(read(), []byte{0x01, 0xab}) || !strings.Contains(config, "I1 = <b 0x01ab>\n") {
					t.Fatal("custom I1 differs between the wire and the exported profile")
				}
			} else if strings.Contains(config, "\nI1 = ") {
				t.Fatal("disabled I1 appears in the exported profile")
			}
			if len(read()) != 9 || len(read()) != 9 || len(read()) != 148 ||
				!strings.Contains(config, "\nJc = 2\nJmin = 9\nJmax = 9\n") {
				t.Fatal("junk packets differ between the wire and the exported profile")
			}
		})
	}
}
