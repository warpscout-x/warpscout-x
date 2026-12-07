package main

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
)

const registrationURL = "https://api.devices.cloudflare.com/v0a4005/reg"

func registerAccount(ctx context.Context, client *http.Client, registrationURL string) (account, error) {
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return account{}, issue("warpKeyCreation", "Could not create a WARP key.")
	}
	data, err := sendRegistration(ctx, client, http.MethodPost, registrationURL, "", map[string]string{
		"key": base64.StdEncoding.EncodeToString(key.PublicKey().Bytes()),
	})
	if err != nil {
		return account{}, err
	}

	var reply struct {
		ID     string `json:"id"`
		Token  string `json:"token"`
		Config struct {
			Peers []struct {
				PublicKey string `json:"public_key"`
			} `json:"peers"`
			Interface struct {
				Addresses struct {
					V4 string `json:"v4"`
				} `json:"addresses"`
			} `json:"interface"`
		} `json:"config"`
	}
	if err := json.Unmarshal(data, &reply); err != nil || len(reply.Config.Peers) == 0 || reply.ID == "" || reply.Token == "" {
		return account{}, issue("incompleteRegistration", "WARP registration returned an incomplete account.")
	}
	a, err := validateAccount(account{
		PrivateKey: base64.StdEncoding.EncodeToString(key.Bytes()),
		PeerKey:    reply.Config.Peers[0].PublicKey,
		IPv4:       reply.Config.Interface.Addresses.V4,
	})
	if err != nil {
		return account{}, err
	}
	if _, err := sendRegistration(ctx, client, http.MethodPatch, registrationURL+"/"+url.PathEscape(reply.ID), reply.Token, map[string]bool{"warp_enabled": true}); err != nil {
		return account{}, err
	}
	return a, nil
}

func sendRegistration(ctx context.Context, client *http.Client, method, url, token string, payload any) ([]byte, error) {
	data, err := json.Marshal(payload)
	if err != nil {
		return nil, issue("registrationRequest", "Could not encode the WARP registration request.")
	}
	req, err := http.NewRequestWithContext(ctx, method, url, bytes.NewReader(data))
	if err != nil {
		return nil, issue("registrationRequest", "Could not create the WARP registration request.")
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("User-Agent", "okhttp/3.12.1")
	req.Header.Set("CF-Client-Version", "a-6.11-2223")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, issue("registrationNetwork", fmt.Sprintf("WARP registration %s could not reach Cloudflare.", method))
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, issueWithValue("registrationHttp", fmt.Sprintf("WARP registration %s returned HTTP %d.", method, resp.StatusCode), resp.StatusCode)
	}
	data, err = io.ReadAll(io.LimitReader(resp.Body, 65537))
	if err != nil || len(data) > 65536 {
		return nil, issue("registrationResponse", "Could not read the bounded WARP registration response.")
	}
	return data, nil
}
