package main

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"strings"
	"time"
)

const (
	speedWarmup   = 1 << 20
	speedMaxBytes = 16 << 20
	speedWindow   = 3 * time.Second
	speedTimeout  = 12 * time.Second
)

const skipDME = "dme"

type speedResult struct {
	mbps *float64
	skip string
}

type endpointSpeedCheck func(context.Context, account, netip.AddrPort, string) speedResult

func (s *scanState) measureSpeeds(ctx context.Context, a account, filter scanFilter, measure endpointSpeedCheck) {
	var candidates []int
	s.Lock()
	for i, row := range s.rows {
		if row.Status != "ok" {
			continue
		}
		// Record the reason even for rows revealed by a later filter edit.
		if strings.EqualFold(row.Colo, "DME") {
			s.rows[i].SpeedSkip = skipDME
		} else if codeOfLength(row.Colo, 3) && filter.matches(row) {
			candidates = append(candidates, i)
		}
	}
	s.speedTotal = len(candidates)
	s.Unlock()
	for _, i := range candidates {
		if ctx.Err() != nil {
			return
		}
		row := s.rows[i]
		measurement := measure(ctx, a, netip.MustParseAddrPort(row.Endpoint), row.Colo)
		if ctx.Err() != nil {
			return
		}
		s.Lock()
		s.rows[i].SpeedMbps = measurement.mbps
		s.rows[i].SpeedSkip = measurement.skip
		s.rows[i].SpeedAttempted = true
		s.speedComplete++
		s.Unlock()
	}
}

func (awg awgSettings) measureEndpointSpeed(ctx context.Context, a account, endpoint netip.AddrPort, node string) speedResult {
	ctx, finish := context.WithTimeout(ctx, speedTimeout)
	defer finish()
	dev, stack, err := openTunnel(a, endpoint, awg)
	if err != nil {
		return speedResult{}
	}
	defer dev.Close()
	stopClose := context.AfterFunc(ctx, dev.Close)
	defer stopClose()

	meta, err := fetchMetadata(ctx, stack)
	if err != nil {
		return speedResult{}
	}
	return speedForNode(node, meta.Colo, func() *float64 {
		downloadCtx, cancelDownload := context.WithCancel(ctx)
		defer cancelDownload()
		resp, err := requestThroughTunnel(downloadCtx, stack, fmt.Sprintf("/__down?bytes=%d", speedMaxBytes))
		if err != nil {
			return nil
		}
		defer resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			return nil
		}
		return sampleDownload(ctx, resp.Body, cancelDownload)
	})
}

func speedForNode(expected, actual string, download func() *float64) speedResult {
	if strings.EqualFold(actual, "DME") {
		return speedResult{skip: skipDME}
	}
	if actual != expected {
		return speedResult{}
	}
	return speedResult{mbps: download()}
}

func sampleDownload(ctx context.Context, body io.Reader, stopDownload context.CancelFunc) *float64 {
	if ctx.Err() != nil {
		return nil
	}
	limited := io.LimitReader(body, speedMaxBytes)
	if _, err := io.CopyN(io.Discard, limited, speedWarmup); err != nil {
		return nil
	}
	start := time.Now()
	timer := time.AfterFunc(speedWindow, stopDownload)
	measured, err := io.Copy(io.Discard, limited)
	withinWindow := timer.Stop()
	if ctx.Err() != nil || measured < 64<<10 || (err != nil && withinWindow) {
		return nil
	}
	elapsed := min(time.Since(start), speedWindow)
	if elapsed <= 0 {
		return nil
	}
	mbps := float64(measured) * 8 / 1e6 / elapsed.Seconds()
	return &mbps
}
