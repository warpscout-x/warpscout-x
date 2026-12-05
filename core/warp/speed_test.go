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
		func(_ context.Context, got account, endpoint netip.AddrPort, node string) *float64 {
			if got != a {
				t.Fatal("speed phase used a different account")
			}
			checked = append(checked, endpoint.String()+" "+node)
			speed := 10.0 * float64(len(checked))
			return &speed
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

func TestSpeedPhaseCancel(t *testing.T) {
	state := &scanState{rows: []scanRow{
		{Endpoint: "188.114.96.2:2408", probeResult: probeResult{Status: "ok", Colo: "FRA", Config: "profile"}},
		{Endpoint: "188.114.96.3:2408", probeResult: probeResult{Status: "ok", Colo: "ARN"}},
	}}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	attempts := 0
	state.measureSpeeds(ctx, account{}, scanFilter{}, func(context.Context, account, netip.AddrPort, string) *float64 {
		attempts++
		cancel()
		return nil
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
