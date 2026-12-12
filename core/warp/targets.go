package main

import (
	"context"
	"encoding/json"
	"net/netip"
	"strings"
)

// Explicit checks use fixed pairs only. Validate the entire input before
// replacing a scan, starting workers or touching the network.
type targetRequest struct {
	Mode  string   `json:"mode"`
	Lines []string `json:"lines"`
}

type checkPlan struct {
	awg        awgSettings
	timeout    int
	durability bool
}

// Do not put custom packet contents in the display metadata.
func (p checkPlan) MarshalJSON() ([]byte, error) {
	mode := "custom"
	switch p.awg.i1 {
	case "":
		mode = "off"
	case firstPacket:
		mode = "default"
	}
	return json.Marshal(struct {
		Jc         int    `json:"jc"`
		Jmin       int    `json:"jmin"`
		Jmax       int    `json:"jmax"`
		I1         string `json:"mode"`
		Timeout    int    `json:"timeout"`
		Durability bool   `json:"durability"`
	}{p.awg.jc, p.awg.jmin, p.awg.jmax, mode, p.timeout, p.durability})
}

type recheckChange struct {
	Endpoint string `json:"endpoint"`
	OldNode  string `json:"old_node"`
	Node     string `json:"node"`
	OldExit  string `json:"old_exit"`
	Exit     string `json:"exit"`
	Status   string `json:"status"`
}

func explicitTargets(raw string) (string, []netip.AddrPort, error) {
	var request targetRequest
	invalid := issue("invalidEndpoint", "Invalid WARP endpoint list.")
	if len(raw) > 32768 || json.Unmarshal([]byte(raw), &request) != nil {
		return "", nil, invalid
	}
	switch request.Mode {
	case "manual", "previous", "current":
	default:
		return "", nil, invalid
	}
	seen := make(map[netip.AddrPort]bool)
	var targets []netip.AddrPort
	for i, line := range request.Lines {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		target, err := allowedEndpoint(line)
		if err != nil {
			return "", nil, issueWithValue("invalidTargetLine", "Invalid WARP endpoint.", i+1)
		}
		if seen[target] {
			continue
		}
		if len(targets) >= maxScanEndpoints {
			return "", nil, issueWithValue("targetLimit", "Too many endpoints.", maxScanEndpoints)
		}
		seen[target] = true
		targets = append(targets, target)
	}
	if len(targets) == 0 {
		return "", nil, invalid
	}
	return request.Mode, targets, nil
}

// Preserve completed rows during a repeat. Only the matching row is replaced
// on completion, so cancellation cannot discard an earlier observation.
func (s *scanState) prepareRepeat(targets []netip.AddrPort) ([]int, error) {
	if s == nil {
		return nil, issue("invalidEndpoint", "No results available.")
	}
	s.Lock()
	defer s.Unlock()
	indices := make([]int, 0, len(targets))
	for _, target := range targets {
		for idx, row := range s.rows {
			if row.Endpoint == target.String() {
				indices = append(indices, idx)
				break
			}
		}
	}
	if !s.done || len(indices) != len(targets) || len(indices) == 0 {
		return nil, issue("invalidEndpoint", "Select existing endpoints.")
	}
	s.repeatTotal = len(indices)
	s.changes = nil
	s.done, s.canceled = false, false
	return indices, nil
}

type planProbe func(checkPlan) endpointProbe

func (s *scanState) repeat(ctx context.Context, a account, indices []int, current *checkPlan, probeFor planProbe) {
	for _, idx := range indices {
		if ctx.Err() != nil {
			return
		}
		s.Lock()
		old := s.rows[idx]
		s.attempts++
		s.Unlock()
		plan := old.Plan
		if current != nil {
			plan = *current
		}
		target := netip.MustParseAddrPort(old.Endpoint)
		opts := scanOptions{count: 1, workers: 1, timeout: plan.timeout, port: int(target.Port()), durability: plan.durability}
		row := checkEndpoint(ctx, a, opts, target, portDiscovery{}, probeFor(plan))
		if row.Status == "canceled" {
			return
		}
		row.Plan = plan
		s.Lock()
		s.rows[idx] = row
		s.changes = append(s.changes, recheckChange{old.Endpoint, old.Colo, row.Colo, old.Exit, row.Exit, row.Status})
		s.Unlock()
	}
}
