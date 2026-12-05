package main

import (
	"context"
	"net/netip"
	"time"

	"github.com/amnezia-vpn/amneziawg-go/v3/tun/netstack"
	"golang.org/x/net/icmp"
	"golang.org/x/net/ipv4"
)

const (
	echoCount   = 10
	echoSpacing = 200 * time.Millisecond
	echoGrace   = 800 * time.Millisecond
)

type echoMetrics struct {
	RTTMS    *float64
	LossPct  float64
	tailLost bool
}

func measureDurability(ctx context.Context, stack *netstack.Net) (echoMetrics, bool) {
	destination := netip.MustParseAddr(tunnelDNS)
	metrics, measured := echoBurst(ctx, stack, destination)
	if measured && metrics.tailLost && ctx.Err() == nil {
		second, again := echoBurst(ctx, stack, destination)
		if !again {
			return echoMetrics{}, false
		}
		if !second.tailLost {
			return second, true
		}
	}
	return metrics, measured
}

func echoBurst(ctx context.Context, stack *netstack.Net, destination netip.Addr) (echoMetrics, bool) {
	socket, err := stack.DialPingAddr(netip.Addr{}, destination)
	if err != nil {
		return echoMetrics{}, false
	}
	defer socket.Close()

	var sent [echoCount]time.Time
	var received [echoCount]bool
	var total time.Duration
	var replies int
	buf := make([]byte, 1500)
	drain := func(until time.Time) {
		if deadline, ok := ctx.Deadline(); ok && deadline.Before(until) {
			until = deadline
		}
		if socket.SetReadDeadline(until) != nil {
			return
		}
		for replies < echoCount && ctx.Err() == nil {
			n, err := socket.Read(buf)
			if err != nil {
				return
			}
			seq, ok := echoSequence(buf[:n])
			if !ok || seq < 0 || seq >= echoCount || received[seq] || sent[seq].IsZero() {
				continue
			}
			received[seq] = true
			total += time.Since(sent[seq])
			replies++
		}
	}

	for seq := range echoCount {
		if ctx.Err() != nil {
			return echoMetrics{}, false
		}
		msg := icmp.Message{Type: ipv4.ICMPTypeEcho, Body: &icmp.Echo{
			ID: 0xbeef, Seq: seq, Data: []byte("warpscout"),
		}}
		wire, err := msg.Marshal(nil)
		if err != nil {
			return echoMetrics{}, false
		}
		sent[seq] = time.Now()
		if _, err := socket.Write(wire); err != nil {
			return echoMetrics{}, false
		}
		drain(sent[seq].Add(echoSpacing))
	}
	drain(time.Now().Add(echoGrace))
	return summarizeEcho(received, replies, total), ctx.Err() == nil
}

func echoSequence(packet []byte) (int, bool) {
	message, err := icmp.ParseMessage(ipv4.ICMPTypeEchoReply.Protocol(), packet)
	if err != nil || message.Type != ipv4.ICMPTypeEchoReply {
		return 0, false
	}
	echo, ok := message.Body.(*icmp.Echo)
	if !ok {
		return 0, false
	}
	return echo.Seq, true
}

func summarizeEcho(received [echoCount]bool, replies int, total time.Duration) echoMetrics {
	metrics := echoMetrics{
		LossPct:  float64(echoCount-replies) * 100 / echoCount,
		tailLost: !received[echoCount-1] && !received[echoCount-2] && !received[echoCount-3],
	}
	if replies > 0 {
		mean := float64(total) / float64(replies) / float64(time.Millisecond)
		metrics.RTTMS = &mean
	}
	return metrics
}
