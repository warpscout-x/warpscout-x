package main

import (
	"context"
	"math/rand/v2"
	"net/netip"
	"sort"
	"strings"
	"sync"
	"unicode"
)

const maxScanEndpoints = 24

type scanOptions struct {
	count, workers, timeout, port int
	durability                    bool
}

func (s scanOptions) validate() error {
	if s.count < 1 || s.count > maxScanEndpoints || s.workers < 1 || s.workers > 3 || s.timeout < 8 || s.timeout > 30 {
		return issue("scanLimits", "Choose 1–24 endpoints, 1–3 workers and an 8–30 second timeout.")
	}
	if s.port == 0 || supportedScanPort(s.port) {
		return nil
	}
	return issue("unsupportedPort", "Choose a supported WARP port.")
}

func supportedScanPort(port int) bool {
	for _, allowed := range scanPorts {
		if port == int(allowed) {
			return true
		}
	}
	return false
}

// Cover distinct /24s first, then sample a different host per additional subnet.
func sampleEndpoints(count int, port uint16) []netip.AddrPort {
	endpoints := make([]netip.AddrPort, 0, count)
	order := rand.Perm(len(ipv4Pools))
	firstHost := make([]int, len(order))
	for i := range count {
		index := order[i%len(order)]
		addr := netip.MustParsePrefix(ipv4Pools[index]).Addr().As4()
		host := rand.IntN(254)
		if i < len(order) {
			firstHost[index] = host
		} else {
			host = (firstHost[index] + 1 + rand.IntN(253)) % 254
		}
		addr[3] = byte(host + 1)
		endpoints = append(endpoints, netip.AddrPortFrom(netip.AddrFrom4(addr), port))
	}
	return endpoints
}

type scanRow struct {
	Endpoint string `json:"endpoint"`
	probeResult
	SpeedMbps      *float64 `json:"speed_mbps,omitempty"`
	SpeedAttempted bool     `json:"speed_attempted"`
	SpeedSkip      string   `json:"speed_skip,omitempty"`
}

type scanState struct {
	sync.Mutex
	total              int
	rows               []scanRow
	done               bool
	canceled           bool
	portChecksTotal    int
	portChecksComplete int
	speedEnabled       bool
	speedTotal         int
	speedComplete      int
}

type scanSnapshot struct {
	Total              int       `json:"total"`
	Complete           int       `json:"complete"`
	Working            int       `json:"working"`
	Failed             int       `json:"failed"`
	Torn               int       `json:"torn"`
	Done               bool      `json:"done"`
	Canceled           bool      `json:"canceled"`
	PortChecksTotal    int       `json:"port_checks_total"`
	PortChecksComplete int       `json:"port_checks_complete"`
	Rows               []scanRow `json:"rows"`
	SpeedTotal         int       `json:"speed_total"`
	SpeedComplete      int       `json:"speed_complete"`
	SpeedEnabled       bool      `json:"speed_enabled"`
}

type scanFilter struct {
	IncludeNodes string `json:"includeNodes"`
	ExcludeNodes string `json:"excludeNodes"`
	IncludeExit  string `json:"includeExit"`
	ExcludeExit  string `json:"excludeExit"`
	Sort         string `json:"sort"`
}

func (s *scanState) snapshot(filter scanFilter) scanSnapshot {
	s.Lock()
	result := scanSnapshot{
		Total: s.total, Complete: len(s.rows), Done: s.done, Canceled: s.canceled,
		PortChecksTotal: s.portChecksTotal, PortChecksComplete: s.portChecksComplete,
		SpeedTotal: s.speedTotal, SpeedComplete: s.speedComplete,
		SpeedEnabled: s.speedEnabled,
		Rows:         make([]scanRow, 0, len(s.rows)),
	}
	for _, row := range s.rows {
		switch row.Status {
		case "ok":
			result.Working++
		case "torn_down":
			result.Torn++
		case "failed":
			result.Failed++
		}
		if filter.shows(row) {
			result.Rows = append(result.Rows, row)
		}
	}
	s.Unlock()
	sortRows(result.Rows, filter.Sort)
	return result
}

func (f scanFilter) matches(row scanRow) bool {
	return matchesCodes(row.Colo, f.IncludeNodes, f.ExcludeNodes) &&
		matchesCodes(row.Exit, f.IncludeExit, f.ExcludeExit)
}

func (f scanFilter) shows(row scanRow) bool {
	if row.Status == "ok" {
		return f.matches(row)
	}
	// Keep diagnostics without metadata while honoring an explicit node exclusion.
	return matchesCodes(row.Colo, "", f.ExcludeNodes)
}

func matchesCodes(value, include, exclude string) bool {
	delimiter := func(ch rune) bool { return ch == ',' || unicode.IsSpace(ch) }
	in := strings.FieldsFunc(include, delimiter)
	out := strings.FieldsFunc(exclude, delimiter)
	if value == "" {
		return len(in) == 0
	}
	contains := func(codes []string) bool {
		for _, code := range codes {
			if strings.EqualFold(value, code) {
				return true
			}
		}
		return false
	}
	return (len(in) == 0 || contains(in)) && !contains(out)
}

func sortRows(rows []scanRow, order string) {
	sort.Slice(rows, func(i, j int) bool {
		a, b := rows[i], rows[j]
		if (a.Status == "ok") != (b.Status == "ok") {
			return a.Status == "ok"
		}
		if order == "speed" {
			if before, equal := metricOrder(a.SpeedMbps, b.SpeedMbps); !equal {
				if a.SpeedMbps == nil || b.SpeedMbps == nil {
					return a.SpeedMbps != nil
				}
				return !before
			}
		}
		if order != "endpoint" {
			if before, equal := metricOrder(a.LossPct, b.LossPct); !equal {
				return before
			}
			if before, equal := metricOrder(a.RTTMS, b.RTTMS); !equal {
				return before
			}
		}
		return a.Endpoint < b.Endpoint
	})
}

func metricOrder(a, b *float64) (before, equal bool) {
	if a == nil || b == nil {
		return a != nil, a == b
	}
	return *a < *b, *a == *b
}

type endpointProbe func(context.Context, account, netip.AddrPort, bool, bool) probeResult

func (s *scanState) run(ctx context.Context, a account, opts scanOptions, endpoints []netip.AddrPort, ports portDiscovery, check endpointProbe) {
	jobs := make(chan netip.AddrPort)
	events := make(chan scanRow, opts.workers)
	var workers sync.WaitGroup
	for range min(opts.workers, len(endpoints)) {
		workers.Go(func() {
			for endpoint := range jobs {
				if ctx.Err() != nil {
					return
				}
				events <- checkEndpoint(ctx, a, opts, endpoint, ports, check)
			}
		})
	}
	go func() {
		defer func() {
			close(jobs)
			workers.Wait()
			close(events)
		}()
		seen := make(map[netip.AddrPort]bool)
		for _, endpoint := range endpoints {
			if seen[endpoint] {
				continue
			}
			seen[endpoint] = true
			select {
			case jobs <- endpoint:
			case <-ctx.Done():
				return
			}
		}
	}()
	for row := range events {
		s.Lock()
		s.rows = append(s.rows, row)
		s.Unlock()
	}
}
