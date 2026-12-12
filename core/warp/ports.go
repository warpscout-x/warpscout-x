package main

import (
	"context"
	"net/netip"
	"slices"
	"time"
)

var scanPorts = [...]uint16{2408, 500, 1701, 4500}

const (
	portSampleSize = 2
	portTimeout    = 2 * time.Second
)

type portProbe func(context.Context, account, netip.AddrPort) bool

type portDiscovery struct {
	responders map[netip.AddrPort]bool
	reachable  map[uint16]bool
}

func (awg awgSettings) probePort(ctx context.Context, a account, endpoint netip.AddrPort) bool {
	dev, _, err := openTunnel(a, endpoint, awg)
	if err != nil {
		return false
	}
	defer dev.Close()
	return waitHandshake(ctx, dev)
}

func (s *scanState) discoverPorts(ctx context.Context, a account, endpoints []netip.AddrPort, check portProbe) portDiscovery {
	found := portDiscovery{make(map[netip.AddrPort]bool), make(map[uint16]bool)}
	for _, sample := range endpoints[:min(len(endpoints), portSampleSize)] {
		for _, port := range scanPorts {
			if ctx.Err() != nil {
				return found
			}
			endpoint := netip.AddrPortFrom(sample.Addr(), port)
			attempt, cancel := context.WithTimeout(ctx, portTimeout)
			reachable := check(attempt, a, endpoint)
			cancel()
			if ctx.Err() != nil {
				return found
			}
			if reachable {
				found.responders[endpoint] = true
				found.reachable[port] = true
			}
			s.Lock()
			s.portChecksComplete++
			s.Unlock()
		}
	}
	return found
}

func (d portDiscovery) candidates(target netip.AddrPort) []uint16 {
	if target.Port() != 0 {
		return []uint16{target.Port()}
	}
	ports := scanPorts
	priority := func(port uint16) int {
		switch {
		case d.responders[netip.AddrPortFrom(target.Addr(), port)]:
			return 0
		case d.reachable[port]:
			return 1
		default:
			return 2
		}
	}
	slices.SortStableFunc(ports[:], func(a, b uint16) int { return priority(a) - priority(b) })
	return ports[:]
}

func checkEndpoint(ctx context.Context, a account, opts scanOptions, target netip.AddrPort, ports portDiscovery, check endpointProbe) scanRow {
	var best scanRow
	for _, port := range ports.candidates(target) {
		endpoint := netip.AddrPortFrom(target.Addr(), port)
		if ctx.Err() != nil {
			return scanRow{Endpoint: endpoint.String(), probeResult: resultWithIssue("canceled", issue("probeCanceled", "Probe canceled."))}
		}
		attempt, cancel := context.WithTimeout(ctx, time.Duration(opts.timeout)*time.Second)
		result := check(attempt, a, endpoint, false, opts.durability)
		cancel()
		if ctx.Err() != nil && result.Status != "canceled" {
			return scanRow{Endpoint: endpoint.String(), probeResult: resultWithIssue("canceled", issue("probeCanceled", "Probe canceled."))}
		}
		row := scanRow{CheckedAt: time.Now().UnixMilli(), Endpoint: endpoint.String(), probeResult: result}
		switch result.Status {
		case "ok", "canceled":
			return row
		}
		if best.Endpoint == "" ||
			(best.hasIssue("noHandshake") && !result.hasIssue("noHandshake")) ||
			(result.Handshake && !best.Handshake) ||
			(result.Status == "torn_down" && best.Status != "torn_down") {
			best = row
		}
	}
	if target.Port() == 0 && best.hasIssue("noHandshake") {
		best.setIssue(issue("noHandshakeAnyPort", "No WARP handshake on any supported UDP port."))
	}
	return best
}
