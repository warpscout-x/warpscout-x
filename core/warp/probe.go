package main

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strconv"
	"strings"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/conn"
	"github.com/amnezia-vpn/amneziawg-go/v3/device"
	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"
)

const (
	tunnelMTU   = 1280
	keepalive   = 25
	metaHost    = "speed.cloudflare.com"
	tunnelDNS   = "1.1.1.1"
	noHandshake = "No WARP handshake before the deadline."
)

var ipv4Pools = [...]string{
	"8.6.112.0/24", "8.34.70.0/24", "8.34.146.0/24", "8.35.211.0/24",
	"8.39.125.0/24", "8.39.204.0/24", "8.39.214.0/24", "8.47.69.0/24",
	"162.159.192.0/24", "162.159.195.0/24",
	"188.114.96.0/24", "188.114.97.0/24", "188.114.98.0/24", "188.114.99.0/24",
}

type account struct {
	PrivateKey string `json:"private_key"`
	PeerKey    string `json:"peer_public_key"`
	IPv4       string `json:"ipv4"`
}

type probeResult struct {
	Status    string   `json:"status"`
	Message   string   `json:"message"`
	Issue     *uiIssue `json:"issue,omitempty"`
	Handshake bool     `json:"handshake"`
	Exit      string   `json:"exit,omitempty"`
	Colo      string   `json:"colo,omitempty"`
	City      string   `json:"city,omitempty"`
	ColoISO   string   `json:"colo_country,omitempty"`
	Config    string   `json:"config,omitempty"`
	ElapsedMS int64    `json:"elapsed_ms"`
	RTTMS     *float64 `json:"rtt_ms,omitempty"`
	LossPct   *float64 `json:"loss_pct,omitempty"`
}

func validateAccount(a account) (account, error) {
	for _, key := range []*string{&a.PrivateKey, &a.PeerKey} {
		raw, err := base64.StdEncoding.Strict().DecodeString(*key)
		if err != nil || len(raw) != 32 || [32]byte(raw) == [32]byte{} {
			return account{}, issue("invalidAccountKeys", "Account must contain valid WireGuard keys.")
		}
		*key = base64.StdEncoding.EncodeToString(raw)
	}
	if a.IPv4 == "" {
		a.IPv4 = "172.16.0.2"
	}
	address, err := netip.ParseAddr(a.IPv4)
	if err != nil || !address.Is4() || !address.IsGlobalUnicast() {
		return account{}, issue("invalidAccountAddress", "Account must contain a usable IPv4 address.")
	}
	a.IPv4 = address.String()
	return a, nil
}

func allowedEndpoint(value string) (netip.AddrPort, error) {
	endpoint, err := netip.ParseAddrPort(value)
	if err == nil && endpoint.Addr().Is4() && supportedScanPort(int(endpoint.Port())) {
		for _, pool := range ipv4Pools {
			if netip.MustParsePrefix(pool).Contains(endpoint.Addr()) {
				return endpoint, nil
			}
		}
	}
	return netip.AddrPort{}, issue("invalidEndpoint", "Enter an IPv4 WARP endpoint from the upstream pools on port 2408, 500, 1701 or 4500.")
}

func renderProfile(a account, endpoint netip.AddrPort, awg awgSettings) string {
	var config strings.Builder
	fmt.Fprintf(&config, "[Interface]\nAddress = %s/32\nPrivateKey = %s\nDNS = 1.1.1.1, 1.0.0.1\nJc = %d\nJmin = %d\nJmax = %d\n",
		a.IPv4, a.PrivateKey, awg.jc, awg.jmin, awg.jmax)
	if awg.i1 != "" {
		fmt.Fprintf(&config, "I1 = %s\n", awg.i1)
	}
	fmt.Fprintf(&config, "\n[Peer]\nPublicKey = %s\nEndpoint = %s\nAllowedIPs = 0.0.0.0/0\nPersistentKeepalive = %d\n", a.PeerKey, endpoint, keepalive)
	return config.String()
}

func tunnelConfig(a account, endpoint netip.AddrPort, awg awgSettings) string {
	privateKey, _ := base64.StdEncoding.DecodeString(a.PrivateKey)
	peerKey, _ := base64.StdEncoding.DecodeString(a.PeerKey)
	var config strings.Builder
	fmt.Fprintf(&config, "private_key=%s\njc=%d\njmin=%d\njmax=%d\n", hex.EncodeToString(privateKey), awg.jc, awg.jmin, awg.jmax)
	if awg.i1 != "" {
		fmt.Fprintf(&config, "i1=%s\n", awg.i1)
	}
	fmt.Fprintf(&config, "replace_peers=true\npublic_key=%s\nendpoint=%s\nallowed_ip=0.0.0.0/0\npersistent_keepalive_interval=%d\n",
		hex.EncodeToString(peerKey), endpoint, keepalive)
	return config.String()
}

func probe(ctx context.Context, a account, endpoint netip.AddrPort, negative bool) (result probeResult) {
	return defaultAWGSettings().runProbe(ctx, a, endpoint, negative, false)
}

func (awg awgSettings) runProbe(ctx context.Context, a account, endpoint netip.AddrPort, negative, durability bool) (result probeResult) {
	started := time.Now()
	defer func() { result.ElapsedMS = time.Since(started).Milliseconds() }()
	if errors.Is(ctx.Err(), context.Canceled) {
		return resultWithIssue("canceled", issue("probeCanceled", "Probe canceled."))
	}
	if negative {
		key, err := ecdh.X25519().GenerateKey(rand.Reader)
		if err != nil {
			return resultWithIssue("failed", issue("controlKeyCreation", "Could not create the negative-control key."))
		}
		a.PrivateKey = base64.StdEncoding.EncodeToString(key.Bytes())
	}
	dev, stack, err := openTunnel(a, endpoint, awg)
	if err != nil {
		return resultWithIssue("failed", err)
	}
	defer dev.Close()

	handshakeCtx, finishHandshake := context.WithTimeout(ctx, 6*time.Second)
	handshake := waitHandshake(handshakeCtx, dev)
	finishHandshake()
	if errors.Is(ctx.Err(), context.Canceled) {
		return resultWithIssue("canceled", issue("probeCanceled", "Probe canceled."))
	}
	if !handshake {
		if negative {
			return resultWithIssue("negative-blocked", issue("controlNoHandshake", "Negative control: no handshake before the deadline."))
		}
		return resultWithIssue("failed", issue("noHandshake", noHandshake))
	}
	if negative {
		result := resultWithIssue("failed", issue("controlHandshake", "Unexpected handshake in the negative control."))
		result.Handshake = true
		return result
	}

	// Closing the device also interrupts the stack's DNS socket on cancellation.
	stopClose := context.AfterFunc(ctx, dev.Close)
	defer stopClose()
	result, err = fetchMetadata(ctx, stack)
	result.Handshake = true
	if err != nil {
		if errors.Is(ctx.Err(), context.Canceled) {
			result.Status = "canceled"
			result.setIssue(issue("probeCanceled", "Probe canceled."))
		} else if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			result.Status = "failed"
			result.setIssue(issue("tunnelDataTimeout", "Timed out after the WARP handshake while checking tunnel data."))
		} else {
			result.Status = "failed"
			result.setIssue(err)
		}
		return result
	}
	result.Status = "ok"
	result.setIssue(issue("tunnelVerified", "Received valid HTTPS metadata through the tunnel."))
	if durability {
		metrics, measured := measureDurability(ctx, stack)
		if ctx.Err() != nil {
			classifyInterrupted(&result, ctx.Err())
			return result
		}
		if !measured {
			result.setIssue(issue("icmpUnavailable", "Received valid tunnel HTTPS metadata. ICMP measurements unavailable."))
		} else {
			result.RTTMS, result.LossPct = metrics.RTTMS, &metrics.LossPct
			if metrics.tailLost {
				result.Status = "torn_down"
				result.setIssue(issue("tunnelTornDown", "Tunnel HTTPS worked, but the last three echoes timed out in both bursts."))
				return result
			}
		}
	}
	result.Config = renderProfile(a, endpoint, awg)
	return result
}

func classifyInterrupted(result *probeResult, err error) {
	if errors.Is(err, context.Canceled) {
		result.Status = "canceled"
		result.setIssue(issue("probeCanceled", "Probe canceled."))
	} else {
		result.Status = "failed"
		result.setIssue(issue("tunnelValidationTimeout", "Timed out before finishing tunnel validation."))
	}
}

func openTunnel(a account, endpoint netip.AddrPort, awg awgSettings) (*device.Device, *netstack.Net, error) {
	tun, stack, err := netstack.CreateNetTUN(
		[]netip.Addr{netip.MustParseAddr(a.IPv4)}, []netip.Addr{netip.MustParseAddr(tunnelDNS)}, tunnelMTU,
	)
	if err != nil {
		return nil, nil, issue("networkStack", "Could not create the userspace network stack.")
	}
	dev := device.NewDevice(tun, conn.NewDefaultBind(), device.NewLogger(device.LogLevelSilent, ""))
	if err := dev.IpcSet(tunnelConfig(a, endpoint, awg)); err != nil {
		dev.Close()
		return nil, nil, issue("tunnelSettings", "AmneziaWG rejected the tunnel settings.")
	}
	if err := dev.Up(); err != nil {
		dev.Close()
		return nil, nil, issue("tunnelSocket", "Could not open the tunnel UDP socket.")
	}
	return dev, stack, nil
}

func fetchMetadata(ctx context.Context, stack *netstack.Net) (probeResult, error) {
	resp, err := requestThroughTunnel(ctx, stack, "/meta")
	if err != nil {
		return probeResult{}, err
	}
	defer resp.Body.Close()
	return parseMetadata(resp.StatusCode, resp.Body)
}

func requestThroughTunnel(ctx context.Context, stack *netstack.Net, path string) (*http.Response, error) {
	ips, err := stack.LookupContextHost(ctx, metaHost)
	if err != nil {
		return nil, issue("tunnelDns", "DNS lookup through the tunnel failed.")
	}
	var dst netip.AddrPort
	for _, ip := range ips {
		addr, err := netip.ParseAddr(ip)
		if err == nil && addr.Is4() {
			dst = netip.AddrPortFrom(addr, 443)
			break
		}
	}
	if !dst.IsValid() {
		return nil, issue("tunnelDnsAddress", "Tunnel DNS returned no IPv4 address for the metadata service.")
	}
	transport := &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return stack.DialContextTCPAddrPort(ctx, dst)
		},
		DisableKeepAlives:  true,
		DisableCompression: true,
	}
	client := &http.Client{Transport: transport, CheckRedirect: rejectRedirect}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, "https://"+metaHost+path, nil)
	if err != nil {
		return nil, issue("tunnelRequest", "Could not create the tunnel request.")
	}
	req.Header.Set("Referer", "https://"+metaHost)
	resp, err := client.Do(req)
	if err != nil {
		return nil, issue("tunnelHttps", "HTTPS request through the tunnel failed.")
	}
	return resp, nil
}

func parseMetadata(code int, body io.Reader) (probeResult, error) {
	if code != http.StatusOK {
		return probeResult{}, issueWithValue("tunnelHttp", fmt.Sprintf("Tunnel metadata service returned HTTP %d.", code), code)
	}
	data, err := io.ReadAll(io.LimitReader(body, 4097))
	if err != nil || len(data) > 4096 {
		return probeResult{}, issue("tunnelResponse", "Could not read the bounded tunnel metadata response.")
	}
	var payload struct {
		Country string `json:"country"`
		Colo    struct {
			IATA string `json:"iata"`
			City string `json:"city"`
			CCA2 string `json:"cca2"`
		} `json:"colo"`
	}
	if err := json.Unmarshal(data, &payload); err != nil || (!codeOfLength(payload.Country, 2) && !codeOfLength(payload.Colo.IATA, 3)) {
		return probeResult{}, issue("invalidTunnelMetadata", "HTTPS response did not contain valid WARP metadata.")
	}
	return probeResult{Exit: payload.Country, Colo: payload.Colo.IATA, City: payload.Colo.City, ColoISO: payload.Colo.CCA2}, nil
}

func codeOfLength(value string, length int) bool {
	if len(value) != length {
		return false
	}
	for _, ch := range value {
		if ch < 'A' || ch > 'Z' {
			return false
		}
	}
	return true
}

func sawHandshake(dev *device.Device) bool {
	state, err := dev.IpcGet()
	if err != nil {
		return false
	}
	for line := range strings.SplitSeq(state, "\n") {
		if timestamp, ok := strings.CutPrefix(line, "last_handshake_time_sec="); ok {
			seconds, _ := strconv.ParseInt(timestamp, 10, 64)
			return seconds > 0
		}
	}
	return false
}

func waitHandshake(ctx context.Context, dev *device.Device) bool {
	tick := time.NewTicker(50 * time.Millisecond)
	defer tick.Stop()
	for {
		if sawHandshake(dev) {
			return true
		}
		select {
		case <-ctx.Done():
			return false
		case <-tick.C:
		}
	}
}

func rejectRedirect(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
