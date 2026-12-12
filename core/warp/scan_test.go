package main

import (
	"context"
	"errors"
	"math/rand/v2"
	"net/netip"
	"reflect"
	"sync/atomic"
	"testing"
	"time"
)

func TestSamplePoolCapacity(t *testing.T) {
	const capacity = len(ipv4Pools) * 254
	for _, count := range []int{-1, 0, 1, len(ipv4Pools), 24, 70, 1000, capacity, capacity + 1} {
		targets := sampleWithRand(count, 2408, rand.New(rand.NewPCG(123, 456)))
		if count < 1 || count > capacity {
			if targets != nil {
				t.Fatalf("accepted invalid count %d", count)
			}
			continue
		}
		if len(targets) != count {
			t.Fatalf("wanted %d targets, got %d", count, len(targets))
		}
		seen := map[netip.Addr]bool{}
		subnets := map[netip.Prefix]int{}
		for i, target := range targets {
			ip := target.Addr()
			prefix := netip.PrefixFrom(ip, 24).Masked()
			host := ip.As4()[3]
			if _, err := allowedEndpoint(target.String()); err != nil || target.Port() != 2408 ||
				host == 0 || host == 255 || seen[ip] || subnets[prefix] != i/len(ipv4Pools) {
				t.Fatalf("invalid sample at %d/%d: %s", i, count, target)
			}
			subnets[prefix]++
			seen[ip] = true
		}
	}
}

func TestPartialScanCountsAttemptsSeparately(t *testing.T) {
	targets := sampleEndpoints(2, 0)
	state := newScanState([]netip.AddrPort{targets[0], targets[0], targets[1]}, true)
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	calls := 0
	state.run(ctx, account{}, scanOptions{workers: 1, timeout: 8}, portDiscovery{},
		func(context.Context, account, netip.AddrPort, bool, bool) probeResult {
			calls++
			switch calls {
			case 1:
				return probeResult{Status: "failed"}
			case 2:
				return probeResult{Status: "ok", Colo: "DME"}
			default:
				cancel()
				return probeResult{Status: "canceled"}
			}
		})
	for _, filter := range []scanFilter{{}, {HideDME: true}} {
		s := state.snapshot(filter)
		if s.Total != 2 || s.Complete != 1 || s.Attempts != 3 || s.Working != 1 || s.Failed != 0 ||
			(len(s.Rows) > 0 && s.Rows[0].CheckedAt <= 0) || s.SpeedComplete != 0 || s.PortChecksComplete != 0 || (len(s.Rows) == 1) != (!filter.HideDME) {
			t.Fatalf("incorrect partial progress: %+v", s)
		}
	}
}

func TestSampleEndpointsAndBounds(t *testing.T) {
	opts := scanOptions{maxScanEndpoints, 3, 8, 2408, true}
	if err := opts.validate(); err != nil {
		t.Fatal(err)
	}
	seen := make(map[netip.AddrPort]bool)
	subnets := make(map[netip.Prefix]int)
	for i, endpoint := range sampleEndpoints(opts.count, uint16(opts.port)) {
		if _, err := allowedEndpoint(endpoint.String()); err != nil || seen[endpoint] {
			t.Fatalf("invalid or duplicate sample endpoint: %s", endpoint)
		}
		addr := endpoint.Addr().As4()
		if addr[3] == 0 || addr[3] == 255 {
			t.Fatalf("reserved address in sample: %s", endpoint)
		}
		seen[endpoint] = true
		prefix := netip.PrefixFrom(endpoint.Addr(), 24).Masked()
		subnets[prefix]++
		if subnets[prefix] > 2 || (i < len(ipv4Pools) && subnets[prefix] != 1) {
			t.Fatalf("uneven sample in %s", prefix)
		}
	}
	if len(seen) != opts.count {
		t.Fatalf("sample size = %d, want %d", len(seen), opts.count)
	}
	for _, opts := range []scanOptions{{0, 1, 15, 2408, false}, {maxScanEndpoints + 1, 1, 15, 2408, false},
		{1, 4, 15, 2408, false}, {1, 1, 5, 2408, false}, {1, 1, 15, 9, false}} {
		if opts.validate() == nil {
			t.Fatalf("invalid options accepted: %+v", opts)
		}
	}
	for _, value := range []string{"[2606:4700:d0::2]:2408", "::ffff:188.114.98.58:2408", "188.114.256.1:2408"} {
		if _, err := allowedEndpoint(value); err == nil {
			t.Fatalf("unsupported or malformed endpoint accepted: %s", value)
		}
	}
}

func TestScanFiltersAndRanking(t *testing.T) {
	zero, loss, rtt := 0.0, 10.0, 50.0
	state := &scanState{total: 5, done: true, rows: []scanRow{
		{Endpoint: "A", probeResult: probeResult{Status: "ok", Colo: "FRA", Exit: "US", ColoISO: "DE"}},
		{Endpoint: "B", probeResult: probeResult{Status: "ok", Colo: "AMS", Exit: "DE", LossPct: &zero, RTTMS: &rtt}},
		{Endpoint: "C", probeResult: probeResult{Status: "ok", Exit: "DE", LossPct: &loss}},
		{Endpoint: "D", probeResult: probeResult{Status: "failed"}},
		{Endpoint: "E", probeResult: probeResult{Status: "torn_down"}},
	}}
	read := func(f scanFilter) []string {
		snapshot := state.snapshot(f)
		if snapshot.Total != 5 || snapshot.Working != 3 || snapshot.Failed != 1 || snapshot.Torn != 1 {
			t.Fatalf("wrong counts: %+v", snapshot)
		}
		var got []string
		for _, row := range snapshot.Rows {
			got = append(got, row.Endpoint)
		}
		return got
	}
	for _, tc := range []struct {
		filter scanFilter
		want   []string
	}{
		{scanFilter{}, []string{"B", "C", "A", "D", "E"}},
		{scanFilter{Sort: "endpoint"}, []string{"A", "B", "C", "D", "E"}},
	} {
		if got := read(tc.filter); !reflect.DeepEqual(got, tc.want) {
			t.Fatalf("filter %+v got %v, want %v", tc.filter, got, tc.want)
		}
	}
}

func TestExcludedNodeHidesWorkingAndTornResults(t *testing.T) {
	state := &scanState{total: 4, rows: []scanRow{
		{Endpoint: "A", probeResult: probeResult{Status: "ok", Colo: "DME", Exit: "RU", Config: "working profile"}},
		{Endpoint: "B", probeResult: probeResult{Status: "torn_down", Colo: "dme", Exit: "RU"}},
		{Endpoint: "C", probeResult: probeResult{Status: "ok", Colo: "ARN", Exit: "RU"}},
		{Endpoint: "D", probeResult: probeResult{Status: "failed"}},
	}}
	filtered := state.snapshot(scanFilter{HideDME: true})
	if filtered.Complete != 4 || len(filtered.Rows) != 2 || filtered.Rows[0].Endpoint != "C" || filtered.Rows[1].Endpoint != "D" {
		t.Fatal("DME exclusion should hide both DME rows and retain the other node and failure")
	}
	if all := state.snapshot(scanFilter{}); len(all.Rows) != 4 {
		t.Fatal("clearing the node exclusion should restore the DME rows")
	}
}

func TestScanWorkersCancelAndReuse(t *testing.T) {
	targets := sampleEndpoints(6, 2408)
	opts := scanOptions{6, 2, 8, 2408, true}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	started := make(chan struct{}, len(targets))
	var active atomic.Int32
	state := newScanState(targets, false)
	finished := make(chan struct{})
	go func() {
		defer close(finished)
		state.run(ctx, account{IPv4: "172.16.0.2"}, opts, portDiscovery{}, func(ctx context.Context, a account, _ netip.AddrPort, negative, durability bool) probeResult {
			if a.IPv4 != "172.16.0.2" || negative || !durability {
				t.Error("worker did not receive the account and validation options")
			}
			deadline, ok := ctx.Deadline()
			if !ok || time.Until(deadline) <= 0 || time.Until(deadline) > 8*time.Second {
				t.Error("worker did not receive an endpoint timeout")
			}
			active.Add(1)
			defer active.Add(-1)
			started <- struct{}{}
			<-ctx.Done()
			if !errors.Is(ctx.Err(), context.Canceled) {
				t.Error("worker did not receive cancellation")
			}
			return probeResult{Status: "canceled"}
		})
	}()
	for range opts.workers {
		select {
		case <-started:
		case <-time.After(2 * time.Second):
			t.Fatal("workers did not start")
		}
	}
	cancel()
	select {
	case <-finished:
	case <-time.After(2 * time.Second):
		t.Fatal("scan did not finish after cancellation")
	}
	partial := state.snapshot(scanFilter{})
	if len(started) != 0 || active.Load() != 0 || partial.Complete != 0 || partial.Attempts != opts.workers {
		t.Fatal("worker bound or cancellation outcome incorrect")
	}
	next := newScanState([]netip.AddrPort{targets[0], targets[0], targets[1]}, false)
	next.run(context.Background(), account{}, opts, portDiscovery{},
		func(context.Context, account, netip.AddrPort, bool, bool) probeResult {
			return probeResult{Status: "failed"}
		})
	if snapshot := next.snapshot(scanFilter{}); snapshot.Total != 2 || snapshot.Complete != 2 || snapshot.Working != 0 || snapshot.Failed != 2 || snapshot.Attempts != 2 {
		t.Fatalf("unexpected all-failed snapshot: %+v", snapshot)
	}
	empty := &scanState{}
	empty.run(context.Background(), account{}, opts, portDiscovery{},
		func(context.Context, account, netip.AddrPort, bool, bool) probeResult {
			t.Fatal("empty scan invoked a worker")
			return probeResult{}
		})
}

func TestEchoMeasurements(t *testing.T) {
	var received [echoCount]bool
	none := summarizeEcho(received, 0, 0)
	if none.RTTMS != nil || none.LossPct != 100 || !none.tailLost {
		t.Fatalf("unexpected zero-reply summary: %+v", none)
	}
	received[echoCount-2] = true
	one := summarizeEcho(received, 1, 12*time.Millisecond)
	if one.RTTMS == nil || *one.RTTMS != 12 || one.LossPct != 90 || one.tailLost {
		t.Fatalf("unexpected one-reply summary: %+v", one)
	}
}

func TestDisplayedRTTAndNumericEndpointOrder(t *testing.T) {
	zero, fast, slow, next := 0.0, 12.11, 12.14, 12.16
	row := func(endpoint string, rtt *float64) scanRow {
		return scanRow{Endpoint: endpoint, probeResult: probeResult{Status: "ok", LossPct: &zero, RTTMS: rtt}}
	}
	rows := []scanRow{row("192.0.2.10:500", &fast), row("192.0.2.2:2408", &slow), row("192.0.2.2:500", &slow), row("192.0.2.1:500", &next), row("192.0.2.3:500", nil), row("192.0.2.4:500", &zero)}
	sortRows(rows, "quality")
	for i, want := range []string{"192.0.2.4:500", "192.0.2.2:500", "192.0.2.2:2408", "192.0.2.10:500", "192.0.2.1:500", "192.0.2.3:500"} {
		if rows[i].Endpoint != want {
			t.Fatalf("position %d: got %s want %s", i, rows[i].Endpoint, want)
		}
	}
	if *rows[1].RTTMS != 12.14 {
		t.Fatal("raw RTT changed")
	}
}
