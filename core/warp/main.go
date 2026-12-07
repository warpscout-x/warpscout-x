package main

// #include <stdlib.h>
import "C"

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"sync"
	"time"
	"unsafe"
)

var controller struct {
	sync.Mutex
	account account
	cancel  context.CancelFunc
	result  *probeResult
	scan    *scanState
}

// Error payloads in the internal C bridge use stable codes. The C signatures
// and WarpProbeFree ownership rules are unchanged.
func encodeIssue(err error) *C.char {
	data, _ := json.Marshal(issueFor(err))
	return C.CString(string(data))
}

//export WarpProbeImport
func WarpProbeImport(data *C.char, length C.int) *C.char {
	if data == nil || length <= 0 || length > 65536 {
		return encodeIssue(issue("accountFileSize", "Choose a WARP account JSON file of at most 64 KiB."))
	}
	var a account
	if err := json.Unmarshal(C.GoBytes(unsafe.Pointer(data), length), &a); err != nil {
		return encodeIssue(issue("invalidAccountJson", "Invalid WARP account JSON."))
	}
	a, err := validateAccount(a)
	if err != nil {
		return encodeIssue(err)
	}
	controller.Lock()
	defer controller.Unlock()
	if controller.cancel != nil {
		return encodeIssue(issue("operationRunning", "An operation is already running."))
	}
	controller.account, controller.result, controller.scan = a, nil, nil
	return nil
}

//export WarpProbeAccount
func WarpProbeAccount() *C.char {
	controller.Lock()
	defer controller.Unlock()
	if controller.account == (account{}) {
		return nil
	}
	data, _ := json.Marshal(controller.account)
	return C.CString(string(data))
}

//export WarpProbeClear
func WarpProbeClear() *C.char {
	controller.Lock()
	defer controller.Unlock()
	if controller.cancel != nil {
		return encodeIssue(issue("cancelActiveOperation", "Cancel the active operation first."))
	}
	controller.account, controller.result, controller.scan = account{}, nil, nil
	return nil
}

//export WarpProbeRegister
func WarpProbeRegister() *C.char {
	controller.Lock()
	defer controller.Unlock()
	if controller.account != (account{}) {
		return encodeIssue(issue("accountAlreadyLoaded", "An account is already loaded."))
	}
	return start(15*time.Second, func(ctx context.Context) probeResult {
		client := &http.Client{Transport: &http.Transport{DisableKeepAlives: true}, CheckRedirect: rejectRedirect}
		a, err := registerAccount(ctx, client, registrationURL)
		if err != nil {
			if errors.Is(ctx.Err(), context.Canceled) {
				return resultWithIssue("canceled", issue("registrationCanceled", "Registration canceled."))
			}
			if errors.Is(ctx.Err(), context.DeadlineExceeded) {
				return resultWithIssue("failed", issue("registrationTimeout", "WARP registration timed out."))
			}
			return resultWithIssue("failed", err)
		}
		controller.Lock()
		controller.account = a
		controller.Unlock()
		return resultWithIssue("registered", issue("registrationComplete", "WARP account registered for this session."))
	})
}

//export WarpProbeStart
func WarpProbeStart(rawEndpoint *C.char, negative C.int) *C.char {
	endpoint, err := allowedEndpoint(strings.TrimSpace(C.GoString(rawEndpoint)))
	if err != nil {
		return encodeIssue(err)
	}
	controller.Lock()
	defer controller.Unlock()
	a := controller.account
	if a == (account{}) {
		return encodeIssue(issue("accountRequired", "Load or register a WARP account first."))
	}
	return start(12*time.Second, func(ctx context.Context) probeResult {
		return probe(ctx, a, endpoint, negative != 0)
	})
}

//export WarpValidateAWG
func WarpValidateAWG(rawSettings *C.char) *C.char {
	if _, err := parseAWGSettings(C.GoString(rawSettings)); err != nil {
		return encodeIssue(err)
	}
	return nil
}

//export WarpScanStart
func WarpScanStart(count, workers, timeout, port, durability, speed C.int, rawFilter, rawSettings *C.char) *C.char {
	opts := scanOptions{int(count), int(workers), int(timeout), int(port), durability != 0}
	if err := opts.validate(); err != nil {
		return encodeIssue(err)
	}
	awg, err := parseAWGSettings(C.GoString(rawSettings))
	if err != nil {
		return encodeIssue(err)
	}
	var speedFilter scanFilter
	if speed != 0 && json.Unmarshal([]byte(C.GoString(rawFilter)), &speedFilter) != nil {
		return encodeIssue(issue("invalidSpeedFilters", "Could not read the filters for the speed test."))
	}
	controller.Lock()
	defer controller.Unlock()
	if controller.cancel != nil {
		return encodeIssue(issue("operationRunning", "An operation is already running."))
	}
	a := controller.account
	if a == (account{}) {
		return encodeIssue(issue("accountRequired", "Load or register a WARP account first."))
	}
	ctx, cancel := context.WithCancel(context.Background())
	targets := sampleEndpoints(opts.count, uint16(opts.port))
	state := &scanState{total: len(targets), speedEnabled: speed != 0}
	if opts.port == 0 {
		state.portChecksTotal = min(len(targets), portSampleSize) * len(scanPorts)
	}
	controller.cancel, controller.scan = cancel, state
	go func() {
		var ports portDiscovery
		if opts.port == 0 {
			ports = state.discoverPorts(ctx, a, targets, awg.probePort)
		}
		if ctx.Err() == nil {
			state.run(ctx, a, opts, targets, ports, awg.runProbe)
		}
		if speed != 0 && ctx.Err() == nil {
			state.measureSpeeds(ctx, a, speedFilter, awg.measureEndpointSpeed)
		}
		controller.Lock()
		state.Lock()
		state.canceled, state.done = ctx.Err() != nil, true
		controller.cancel = nil
		state.Unlock()
		controller.Unlock()
		cancel()
	}()
	return nil
}

//export WarpScanSnapshot
func WarpScanSnapshot(rawFilter *C.char) *C.char {
	controller.Lock()
	state := controller.scan
	controller.Unlock()
	if state == nil {
		return nil
	}
	var filter scanFilter
	if err := json.Unmarshal([]byte(C.GoString(rawFilter)), &filter); err != nil {
		return nil
	}
	data, _ := json.Marshal(state.snapshot(filter))
	return C.CString(string(data))
}

// start is called with controller locked.
func start(timeout time.Duration, run func(context.Context) probeResult) *C.char {
	if controller.cancel != nil {
		return encodeIssue(issue("operationRunning", "An operation is already running."))
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	controller.cancel, controller.result = cancel, nil
	go func() {
		result := run(ctx)
		cancel()
		controller.Lock()
		controller.cancel, controller.result = nil, &result
		controller.Unlock()
	}()
	return nil
}

//export WarpProbeResult
func WarpProbeResult() *C.char {
	controller.Lock()
	defer controller.Unlock()
	if controller.result == nil {
		return nil
	}
	data, _ := json.Marshal(controller.result)
	controller.result = nil
	return C.CString(string(data))
}

//export WarpProbeCancel
func WarpProbeCancel() {
	controller.Lock()
	defer controller.Unlock()
	if controller.cancel != nil {
		controller.cancel()
	}
}

//export WarpProbeFree
func WarpProbeFree(value *C.char) { C.free(unsafe.Pointer(value)) }

func main() {}
