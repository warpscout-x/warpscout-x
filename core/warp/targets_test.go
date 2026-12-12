package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/netip"
	"strings"
	"testing"
	"time"
)

func TestExplicitTargets(t *testing.T) {
	encode := func(lines ...string) string { b, _ := json.Marshal(targetRequest{"manual", lines}); return string(b) }
	mode, targets, err := explicitTargets(encode(" 188.114.96.5:2408 ", "", "188.114.96.5:02408", "188.114.96.5:500"))
	if err != nil || mode != "manual" || len(targets) != 2 || targets[0].Port() != 2408 || targets[1].Port() != 500 {
		t.Fatalf("targets %v %v", targets, err)
	}
	for _, value := range []string{"127.0.0.1:500", "192.0.2.1:2408", "188.114.96.1:0", "188.114.96.1:80", "188.114.96.1", "[::1]:2408", "name:500", "188.114.96.1:500\x00"} {
		_, list, err := explicitTargets(encode("188.114.96.5:500", "", value))
		if err == nil || issueFor(err).Value != 3 || len(list) != 0 {
			t.Errorf("accepted invalid line %q", value)
		}
	}
	for _, raw := range []string{"", "{}", encode(" "), `{"mode":"auto","lines":["188.114.96.5:500"]}`} {
		if _, _, err := explicitTargets(raw); err == nil {
			t.Error("accepted missing or unknown mode")
		}
	}
	lines := []string{}
	for i := 1; i <= maxScanEndpoints; i++ {
		lines = append(lines, fmt.Sprintf("188.114.96.%d:500", i))
	}
	if _, _, err := explicitTargets(encode(append(lines, lines[0])...)); err != nil {
		t.Fatal(err)
	}
	if _, _, err := explicitTargets(encode(append(lines, "188.114.97.1:500")...)); err == nil || issueFor(err).Code != "targetLimit" {
		t.Fatal("missing limit")
	}
}

func TestRepeatFixedPairAndMetadata(t *testing.T) {
	for _, tc := range []struct {
		node, exit, status string
		useCurrent         bool
	}{
		{"ARN", "RU", "ok", false}, {"FRA", "RU", "ok", true}, {"ARN", "DE", "ok", true}, {"DME", "RU", "ok", false}, {"", "", "failed", false}, {"", "", "torn_down", true},
	} {
		old := checkPlan{defaultAWGSettings(), 8, true}
		target := netip.MustParseAddrPort("188.114.96.5:500")
		speed := 20.0
		state := &scanState{done: true, total: 1, rows: []scanRow{{Plan: old, Endpoint: target.String(), SpeedMbps: &speed, probeResult: probeResult{Status: "ok", Colo: "ARN", Exit: "RU", Config: "old"}}}}
		indices, err := state.prepareRepeat([]netip.AddrPort{target})
		if err != nil {
			t.Fatal(err)
		}
		var current *checkPlan
		want := old
		if tc.useCurrent {
			want.timeout = 10
			want.durability = false
			want.awg.i1 = ""
			current = &want
		}
		state.repeat(t.Context(), account{}, indices, current, func(plan checkPlan) endpointProbe {
			if plan != want {
				t.Fatal("wrong settings")
			}
			return func(ctx context.Context, _ account, got netip.AddrPort, negative, durable bool) probeResult {
				end, ok := ctx.Deadline()
				if got != target || negative || durable != want.durability || !ok || time.Until(end) > time.Duration(want.timeout)*time.Second {
					t.Fatal("wrong attempt")
				}
				r := probeResult{Status: tc.status, Colo: tc.node, Exit: tc.exit}
				if tc.status == "ok" {
					r.Config = "fresh"
				}
				return r
			}
		})
		snap := state.snapshot(scanFilter{HideDME: true})
		if snap.Attempts != 1 || snap.Complete != 1 || len(snap.Changes) != 1 || snap.Changes[0].OldNode != "ARN" || snap.Changes[0].OldExit != "RU" || snap.Changes[0].Node != tc.node || snap.Changes[0].Exit != tc.exit || (len(snap.Rows) == 0) != (tc.node == "DME") {
			t.Fatal("incorrect snapshot")
		}
		row := state.rows[0]
		if row.SpeedMbps != nil || row.Config == "old" || (row.Config == "fresh") != (tc.status == "ok") || row.CheckedAt <= 0 || row.Plan != want {
			t.Fatal("stale data")
		}
	}
}

func TestRepeatCancellationAndValidation(t *testing.T) {
	a := netip.MustParseAddrPort("188.114.96.1:500")
	b := netip.MustParseAddrPort("188.114.96.2:500")
	state := &scanState{done: true, total: 2, rows: []scanRow{{Endpoint: a.String()}, {Endpoint: b.String(), probeResult: probeResult{Config: "original"}}}}
	if _, err := state.prepareRepeat([]netip.AddrPort{a, netip.AddrPortFrom(a.Addr(), 2408)}); err == nil || !state.done {
		t.Fatal("accepted nonexistent row")
	}
	indices, err := state.prepareRepeat([]netip.AddrPort{a, b})
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	state.repeat(ctx, account{}, indices, nil, func(checkPlan) endpointProbe {
		return func(_ context.Context, _ account, target netip.AddrPort, _, _ bool) probeResult {
			if target == b {
				cancel()
			}
			return probeResult{Status: "ok", Config: "replacement"}
		}
	})
	if len(state.changes) != 1 || state.rows[0].Config != "replacement" || state.rows[1].Config != "original" {
		t.Fatal("partial results lost")
	}
}

func TestPlanSummaryOmitsPacketContents(t *testing.T) {
	plan := checkPlan{awgSettings{1, 2, 3, "sensitive fixture"}, 15, true}
	data, err := json.Marshal(scanRow{Plan: plan})
	if err != nil || strings.Contains(string(data), "sensitive") || !strings.Contains(string(data), `"mode":"custom"`) || !strings.Contains(string(data), `"timeout":15`) {
		t.Fatal("unsafe or incomplete plan summary")
	}
}
