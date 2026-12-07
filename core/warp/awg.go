package main

import (
	"encoding/hex"
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
)

const (
	junkCount   = 6
	junkMin     = 10
	junkMax     = 50
	firstPacket = "<r 2><b 0x858000010001000000000669636c6f756403636f6d0000010001c00c000100010000105a00044d583737>"
)

// awgSettings is the resolved configuration shared by all phases of one scan.
type awgSettings struct {
	jc, jmin, jmax int
	i1             string
}

func defaultAWGSettings() awgSettings {
	return awgSettings{junkCount, junkMin, junkMax, firstPacket}
}

func parseAWGSettings(raw string) (awgSettings, error) {
	var request struct {
		Jc     int    `json:"jc"`
		Jmin   int    `json:"jmin"`
		Jmax   int    `json:"jmax"`
		I1Mode string `json:"i1Mode"`
		I1     string `json:"i1"`
	}
	if len(raw) > 16384 || json.Unmarshal([]byte(raw), &request) != nil {
		return awgSettings{}, issue("invalidAwgSettings", "Could not read the AmneziaWG settings.")
	}
	if request.Jc < 1 || request.Jc > 128 {
		return awgSettings{}, issue("junkCountRange", "Jc must be between 1 and 128.")
	}
	if request.Jmin < 1 || request.Jmax > tunnelMTU || request.Jmin > request.Jmax {
		return awgSettings{}, issueWithValue("junkSizeRange", fmt.Sprintf("Use 1–%d bytes for Jmin and Jmax, with Jmin no larger than Jmax.", tunnelMTU), tunnelMTU)
	}
	settings := awgSettings{jc: request.Jc, jmin: request.Jmin, jmax: request.Jmax}
	switch request.I1Mode {
	case "default":
		settings.i1 = firstPacket
	case "off":
	case "custom":
		var err error
		settings.i1, err = parseI1(request.I1)
		if err != nil {
			return awgSettings{}, err
		}
	default:
		return awgSettings{}, issue("invalidPacketMode", "Choose an I1 packet mode.")
	}
	return settings, nil
}

func parseI1(spec string) (string, error) {
	invalid := issue("invalidPacketTags", "Enter one line of I1 tags: <b 0x…>, <r N>, <rc N>, <rd N> or <t>.")
	if len(spec) > 8192 || strings.ContainsFunc(spec, func(ch rune) bool {
		return ch != '\t' && (ch < ' ' || ch > '~')
	}) {
		return "", invalid
	}
	var packet strings.Builder
	size := 0
	for remaining := strings.TrimSpace(spec); remaining != ""; {
		body, next, closed := strings.Cut(remaining[1:], ">")
		if remaining[0] != '<' || !closed {
			return "", invalid
		}
		fields := strings.Fields(body)
		n, ok := i1TagSize(fields)
		if !ok {
			return "", invalid
		}
		size += n
		if size > tunnelMTU {
			return "", issueWithValue("packetSizeRange", fmt.Sprintf("I1 must produce at most %d bytes.", tunnelMTU), tunnelMTU)
		}
		packet.WriteByte('<')
		packet.WriteString(strings.Join(fields, " "))
		packet.WriteByte('>')
		remaining = strings.TrimSpace(next)
	}
	if size == 0 {
		return "", invalid
	}
	return packet.String(), nil
}

func i1TagSize(fields []string) (int, bool) {
	if len(fields) == 1 && fields[0] == "t" {
		return 4, true
	}
	if len(fields) != 2 {
		return 0, false
	}
	switch fields[0] {
	case "b":
		value, ok := strings.CutPrefix(fields[1], "0x")
		decoded, err := hex.DecodeString(value)
		return len(decoded), ok && err == nil && len(decoded) > 0
	case "r", "rc", "rd":
		n, err := strconv.ParseUint(fields[1], 10, 16)
		return int(n), err == nil && n > 0
	default:
		return 0, false
	}
}
