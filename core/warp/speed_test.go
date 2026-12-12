package main

import (
	"bytes"
	"context"
	"net/netip"
	"reflect"
	"testing"
)

func TestSpeedPhaseFiltersRanksAndPreservesProfiles(t *testing.T) {
	state := &scanState{rows: []scanRow{
		{Endpoint: "188.114.96.2:2408", probeResult: probeResult{Status: "ok", Colo: "FRA", Config: "first"}},
		{Endpoint: "188.114.96.3:2408", probeResult: probeResult{Status: "ok", Colo: "DME"}},
		{Endpoint: "188.114.96.4:2408", probeResult: probeResult{Status: "ok", Colo: "ARN", Config: "second"}},
		{Endpoint: "188.114.96.5:2408", probeResult: probeResult{Status: "ok", Colo: "AMS"}},
		{Endpoint: "188.114.96.6:2408", probeResult: probeResult{Status: "torn_down", Colo: "FRA"}},
		{Endpoint: "188.114.96.7:2408", probeResult: probeResult{Status: "ok"}},
	}}
	a := account{IPv4: "172.16.0.2"}
	var checked []string
	filter := scanFilter{ExcludeNodes: "AMS", Sort: "speed"}
	state.measureSpeeds(context.Background(), a, filter,
		func(_ context.Context, got account, endpoint netip.AddrPort, node string) speedResult {
			if got != a {
				t.Fatal("speed phase used a different account")
			}
			checked = append(checked, endpoint.String()+" "+node)
			speed := 10.0 * float64(len(checked))
			return speedResult{mbps: &speed}
		})
	if !reflect.DeepEqual(checked, []string{"188.114.96.2:2408 FRA", "188.114.96.4:2408 ARN"}) {
		t.Fatalf("unexpected speed candidates: %v", checked)
	}
	snapshot := state.snapshot(filter)
	if snapshot.SpeedTotal != 2 || snapshot.SpeedComplete != 2 ||
		snapshot.Rows[0].Config != "second" || snapshot.Rows[1].Config != "first" {
		t.Fatal("speed phase did not preserve the profiles or sort by measured throughput")
	}
}

func TestSpeedSkipAfterFilterEdit(t *testing.T) {
	state := &scanState{speedEnabled: true, rows: []scanRow{
		{probeResult: probeResult{Status: "ok", Colo: "DME"}},
		{probeResult: probeResult{Status: "failed", Colo: "DME"}},
	}}
	filter := scanFilter{ExcludeNodes: "dme"}
	state.measureSpeeds(context.Background(), account{}, filter, nil)
	if len(state.snapshot(filter).Rows) != 0 {
		t.Fatal("DME exclusion ignored")
	}
	shown := state.snapshot(scanFilter{})
	if shown.SpeedTotal != 0 || shown.SpeedComplete != 0 || len(shown.Rows) != 2 ||
		shown.Rows[0].SpeedSkip != "dme" || shown.Rows[0].SpeedAttempted || shown.Rows[1].SpeedSkip != "" {
		t.Fatal("revealing DME must explain skips only for working rows without counting a test")
	}
}

func TestSpeedNodeRecheck(t *testing.T) {
	for _, actual := range []string{"DME", "dme", "ARN", "AMS", ""} {
		state := &scanState{speedEnabled: true, rows: []scanRow{{
			Endpoint: "192.0.2.1:2408", probeResult: probeResult{Status: "ok", Colo: "ARN", Config: "original"},
		}}}
		downloads := 0
		state.measureSpeeds(context.Background(), account{}, scanFilter{}, func(_ context.Context, _ account, _ netip.AddrPort, expected string) speedResult {
			return speedForNode(expected, actual, func() *float64 {
				downloads++
				return nil // Ordinary download failure.
			})
		})
		row := state.rows[0]
		if (actual == "ARN") != (downloads == 1) || downloads > 1 ||
			(row.SpeedSkip == "dme") != (actual == "DME" || actual == "dme") ||
			row.SpeedMbps != nil || row.Colo != "ARN" || row.Config != "original" ||
			!row.SpeedAttempted || state.speedComplete != 1 || state.speedTotal != 1 {
			t.Fatalf("incorrect speed recheck for %q", actual)
		}
	}
}

func TestSpeedPhaseCancel(t *testing.T) {
	state := &scanState{rows: []scanRow{
		{Endpoint: "188.114.96.2:2408", probeResult: probeResult{Status: "ok", Colo: "FRA", Config: "profile"}},
		{Endpoint: "188.114.96.3:2408", probeResult: probeResult{Status: "ok", Colo: "ARN"}},
	}}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	attempts := 0
	state.measureSpeeds(ctx, account{}, scanFilter{}, func(context.Context, account, netip.AddrPort, string) speedResult {
		attempts++
		cancel()
		return speedResult{}
	})
	if attempts != 1 || state.speedComplete != 0 || state.rows[0].SpeedAttempted || state.rows[0].Config != "profile" {
		t.Fatal("cancellation started another transfer or changed a working profile")
	}
}

func TestSampleDownloadByteBudget(t *testing.T) {
	source := bytes.NewReader(make([]byte, speedMaxBytes+1))
	if got := sampleDownload(context.Background(), source, func() {}); got == nil || *got <= 0 || source.Len() != 1 {
		t.Fatal("speed sampler did not enforce its total download byte budget")
	}
	short := bytes.NewReader(make([]byte, speedWarmup+1024))
	if sampleDownload(context.Background(), short, func() {}) != nil {
		t.Fatal("a short transfer produced a speed result")
	}
}
