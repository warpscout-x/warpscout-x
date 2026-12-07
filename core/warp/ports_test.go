package main

import (
	"context"
	"errors"
	"net/netip"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestAutoPortsFindAndValidatePerEndpoint(t *testing.T) {
	first := netip.MustParseAddrPort("188.114.96.5:0")
	second := netip.MustParseAddrPort("188.114.97.7:0")
	third := netip.MustParseAddrPort("188.114.98.9:0")
	a := account{IPv4: "172.16.0.2"}
	state := &scanState{portChecksTotal: 8}
	found := state.discoverPorts(t.Context(), a, []netip.AddrPort{first, second, third},
		func(ctx context.Context, got account, endpoint netip.AddrPort) bool {
			deadline, ok := ctx.Deadline()
			if got != a || !ok || time.Until(deadline) > portTimeout || endpoint.Addr() == third.Addr() {
				t.Fatal("invalid port discovery probe", endpoint)
			}
			return endpoint.Port() == 500 && endpoint.Addr() == first.Addr() ||
				endpoint.Port() == 1701 && endpoint.Addr() == second.Addr()
		})
	if snapshot := state.snapshot(scanFilter{}); snapshot.PortChecksComplete != snapshot.PortChecksTotal || snapshot.Complete != 0 {
		t.Fatal("discovery should count attempts separately from validated endpoints")
	}
	for _, tc := range []struct {
		target netip.AddrPort
		tried  []uint16
	}{
		{first, []uint16{500}},
		{second, []uint16{1701}},
		{third, []uint16{500, 1701, 2408, 4500}},
	} {
		var tried []uint16
		workingPort := tc.tried[len(tc.tried)-1]
		row := checkEndpoint(t.Context(), a, scanOptions{timeout: 8, durability: true}, tc.target, found,
			func(_ context.Context, got account, endpoint netip.AddrPort, negative, durability bool) probeResult {
				if got != a || endpoint.Addr() != tc.target.Addr() || negative || !durability {
					t.Fatal("invalid full probe", endpoint)
				}
				tried = append(tried, endpoint.Port())
				if endpoint.Port() == workingPort {
					return probeResult{Status: "ok", Handshake: true, Config: renderProfile(a, endpoint, defaultAWGSettings())}
				}
				// A handshake on a preferred port does not make it an exportable result.
				return probeResult{Status: "failed", Handshake: true}
			})
		endpoint := netip.AddrPortFrom(tc.target.Addr(), workingPort).String()
		if !slices.Equal(tried, tc.tried) || row.Endpoint != endpoint ||
			!strings.Contains(row.Config, "Endpoint = "+endpoint+"\n") {
			t.Fatalf("target %s tried %v and returned %s", tc.target, tried, row.Endpoint)
		}
	}
}

func TestPortFallbackAndManualMode(t *testing.T) {
	for _, port := range []uint16{0, 1701} {
		target := netip.AddrPortFrom(netip.MustParseAddr("188.114.96.5"), port)
		var tried []uint16
		row := checkEndpoint(t.Context(), account{}, scanOptions{timeout: 8}, target, portDiscovery{},
			func(_ context.Context, _ account, endpoint netip.AddrPort, _, _ bool) probeResult {
				tried = append(tried, endpoint.Port())
				return resultWithIssue("failed", issue("noHandshake", noHandshake))
			})
		if port == 0 {
			if !slices.Equal(tried, scanPorts[:]) || !row.hasIssue("noHandshakeAnyPort") || !strings.Contains(row.Message, "any supported UDP port") {
				t.Fatal("Auto should try all ports when discovery has no hits")
			}
		} else if !slices.Equal(tried, []uint16{port}) || !row.hasIssue("noHandshake") || row.Message != noHandshake {
			t.Fatal("manual mode should only try the selected port and keep the original diagnostic")
		}
	}
}

func TestCancelPortDiscoveryAndFallback(t *testing.T) {
	target := netip.MustParseAddrPort("188.114.96.5:0")
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	state := &scanState{portChecksTotal: len(scanPorts)}
	discoveryCalls := 0
	state.discoverPorts(ctx, account{}, []netip.AddrPort{target},
		func(attempt context.Context, _ account, _ netip.AddrPort) bool {
			discoveryCalls++
			cancel()
			if !errors.Is(attempt.Err(), context.Canceled) {
				t.Fatal("discovery attempt did not receive cancellation")
			}
			return false
		})
	if discoveryCalls != 1 || state.snapshot(scanFilter{}).PortChecksComplete != 0 {
		t.Fatal("discovery dispatched more work after cancellation")
	}

	mainCtx, stop := context.WithCancel(t.Context())
	defer stop()
	validationCalls := 0
	row := checkEndpoint(mainCtx, account{}, scanOptions{timeout: 8}, target, portDiscovery{},
		func(attempt context.Context, _ account, _ netip.AddrPort, _, _ bool) probeResult {
			validationCalls++
			stop()
			if !errors.Is(attempt.Err(), context.Canceled) {
				t.Fatal("validation attempt did not receive cancellation")
			}
			return resultWithIssue("failed", issue("noHandshake", noHandshake))
		})
	if validationCalls != 1 || row.Status != "canceled" {
		t.Fatalf("validation dispatched %d calls and returned %s after cancellation", validationCalls, row.Status)
	}
}
