package main

import (
	"context"
	"math"
	"math/rand/v2"
	"net/netip"
	"sort"
	"strings"
	"sync"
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

func sampleEndpoints(count int, port uint16) []netip.AddrPort {
	return sampleWithRand(count, port, rand.New(rand.NewPCG(rand.Uint64(), rand.Uint64())))
}

// Draw one host per /24 each round, without replacement within a subnet.
func sampleWithRand(count int, port uint16, rng *rand.Rand) []netip.AddrPort {
	const hosts = 254
	if count < 1 || count > len(ipv4Pools)*hosts {
		return nil
	}
	endpoints := make([]netip.AddrPort, 0, count)
	order := rng.Perm(len(ipv4Pools))
	var shuffled [len(ipv4Pools)][]int
	for i := range count {
		index := order[i%len(order)]
		addr := netip.MustParsePrefix(ipv4Pools[index]).Addr().As4()
		if shuffled[index] == nil {
			shuffled[index] = rng.Perm(hosts)
		}
		addr[3] = byte(shuffled[index][i/len(order)] + 1)
		endpoints = append(endpoints, netip.AddrPortFrom(netip.AddrFrom4(addr), port))
	}
	return endpoints
}

type scanRow struct {
	Plan      checkPlan `json:"plan"`
	CheckedAt int64     `json:"checked_at_ms"`
	Endpoint  string    `json:"endpoint"`
	probeResult
	SpeedMbps      *float64 `json:"speed_mbps,omitempty"`
	SpeedAttempted bool     `json:"speed_attempted"`
	SpeedSkip      string   `json:"speed_skip,omitempty"`
}

type scanState struct {
	plan        checkPlan
	repeatTotal int
	changes     []recheckChange
	manual      bool
	sync.Mutex
	targets            []netip.AddrPort
	attempts           int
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
	Manual             bool            `json:"manual,omitempty"`
	RepeatTotal        int             `json:"repeat_total,omitempty"`
	Changes            []recheckChange `json:"changes,omitempty"`
	Attempts           int             `json:"attempts"`
	Total              int             `json:"total"`
	Complete           int             `json:"complete"`
	Working            int             `json:"working"`
	Failed             int             `json:"failed"`
	Torn               int             `json:"torn"`
	Done               bool            `json:"done"`
	Canceled           bool            `json:"canceled"`
	PortChecksTotal    int             `json:"port_checks_total"`
	PortChecksComplete int             `json:"port_checks_complete"`
	Rows               []scanRow       `json:"rows"`
	SpeedTotal         int             `json:"speed_total"`
	SpeedComplete      int             `json:"speed_complete"`
	SpeedEnabled       bool            `json:"speed_enabled"`
}

type scanFilter struct {
	HideDME bool   `json:"hideDme"`
	Sort    string `json:"sort"`
}

func (s *scanState) snapshot(filter scanFilter) scanSnapshot {
	s.Lock()
	result := scanSnapshot{
		Manual: s.manual, RepeatTotal: s.repeatTotal, Changes: append([]recheckChange(nil), s.changes...),
		Attempts: s.attempts,
		Total:    s.total, Complete: len(s.rows), Done: s.done, Canceled: s.canceled,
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

func (f scanFilter) shows(row scanRow) bool {
	return !f.HideDME || !strings.EqualFold(row.Colo, "DME")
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
			if a.RTTMS != nil && b.RTTMS != nil {
				left, right := math.Round(*a.RTTMS*10), math.Round(*b.RTTMS*10)
				if left != right {
					return left < right
				}
			} else if before, equal := metricOrder(a.RTTMS, b.RTTMS); !equal {
				return before
			}
		}
		left, errA := netip.ParseAddrPort(a.Endpoint)
		right, errB := netip.ParseAddrPort(b.Endpoint)
		if errA == nil && errB == nil {
			return left.Compare(right) < 0
		}
		if (errA == nil) != (errB == nil) {
			return errA == nil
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

func newScanState(endpoints []netip.AddrPort, speed bool) *scanState {
	s := &scanState{speedEnabled: speed}
	seen := make(map[netip.AddrPort]bool)
	for _, target := range endpoints {
		if !seen[target] {
			seen[target] = true
			s.targets = append(s.targets, target)
		}
	}
	s.total = len(s.targets)
	if s.total > 0 && s.targets[0].Port() == 0 {
		s.portChecksTotal = min(s.total, portSampleSize) * len(scanPorts)
	}
	return s
}

func (s *scanState) run(ctx context.Context, a account, opts scanOptions, ports portDiscovery, check endpointProbe) {
	counted := func(ctx context.Context, a account, endpoint netip.AddrPort, negative, durability bool) probeResult {
		s.Lock()
		s.attempts++
		s.Unlock()
		return check(ctx, a, endpoint, negative, durability)
	}
	jobs := make(chan netip.AddrPort)
	events := make(chan scanRow, opts.workers)
	var workers sync.WaitGroup
	for range min(opts.workers, s.total) {
		workers.Go(func() {
			for endpoint := range jobs {
				if ctx.Err() != nil {
					return
				}
				row := checkEndpoint(ctx, a, opts, endpoint, ports, counted)
				if row.Status != "canceled" {
					events <- row
				}
			}
		})
	}
	go func() {
		defer func() {
			close(jobs)
			workers.Wait()
			close(events)
		}()
		for _, endpoint := range s.targets {
			select {
			case jobs <- endpoint:
			case <-ctx.Done():
				return
			}
		}
	}()
	for row := range events {
		s.Lock()
		row.Plan = s.plan
		s.rows = append(s.rows, row)
		s.Unlock()
	}
}
