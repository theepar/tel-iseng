// Package magma talks to the MAGMA Indonesia API (PVMBG). Credentials and the
// bearer token stay on the server; clients only see trimmed, cached results.
//
// Login is limited to one successful login per hour per app id, so the token
// is persisted in SQLite and reused across restarts until it expires, and no
// second login is attempted within an hour of a successful one.
package magma

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"sync"
	"time"
)

const (
	keyToken      = "token"
	keyLoginBlock = "login_block"

	loginPath     = "/api/login/stakeholder"
	loginInterval = time.Hour
	failBackoff   = 5 * time.Minute
	tokenMargin   = 2 * time.Minute
	defaultTTL    = 55 * time.Minute
)

var (
	ErrLoginBlocked = errors.New("magma: login blocked by rate limit")
	ErrUnauthorized = errors.New("magma: unauthorized")
)

type Client struct {
	BaseURL   string
	AppID     string
	SecretKey string
	HTTP      *http.Client
	Cache     *Cache
	Now       func() time.Time

	mu sync.Mutex // serializes logins
}

func NewClient(baseURL, appID, secret string, cache *Cache) *Client {
	return &Client{
		BaseURL:   baseURL,
		AppID:     appID,
		SecretKey: secret,
		HTTP:      &http.Client{Timeout: 20 * time.Second},
		Cache:     cache,
		Now:       time.Now,
	}
}

type tokenRecord struct {
	Token     string    `json:"token"`
	ExpiredAt time.Time `json:"expired_at"`
}

func (c *Client) token(ctx context.Context) (string, error) {
	c.mu.Lock()
	defer c.mu.Unlock()

	now := c.Now()
	if e, err := c.Cache.Get(ctx, keyToken); err != nil {
		return "", err
	} else if e != nil {
		var rec tokenRecord
		if json.Unmarshal(e.Value, &rec) == nil && rec.Token != "" && now.Add(tokenMargin).Before(rec.ExpiredAt) {
			return rec.Token, nil
		}
	}
	if e, err := c.Cache.Get(ctx, keyLoginBlock); err != nil {
		return "", err
	} else if e != nil && now.Before(e.FreshUntil) {
		return "", ErrLoginBlocked
	}
	return c.login(ctx)
}

func (c *Client) block(ctx context.Context, until time.Time) {
	c.Cache.Put(ctx, keyLoginBlock, []byte("{}"), until, until.Add(time.Minute))
}

func (c *Client) login(ctx context.Context) (string, error) {
	body, _ := json.Marshal(map[string]string{"app_id": c.AppID, "secret_key": c.SecretKey})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.BaseURL+loginPath, bytes.NewReader(body))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")

	resp, err := c.HTTP.Do(req)
	if err != nil {
		return "", fmt.Errorf("magma login: %w", err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))

	now := c.Now()
	switch {
	case resp.StatusCode == http.StatusTooManyRequests:
		c.block(ctx, now.Add(retryAfter(resp.Header.Get("Retry-After"), loginInterval)))
		return "", ErrLoginBlocked
	case resp.StatusCode >= 300:
		// Do not hammer the login endpoint with bad credentials.
		c.block(ctx, now.Add(failBackoff))
		return "", fmt.Errorf("magma login: HTTP %d", resp.StatusCode)
	}

	var doc any
	if err := json.Unmarshal(raw, &doc); err != nil {
		return "", fmt.Errorf("magma login: bad JSON: %w", err)
	}
	tok := findString(doc, "token", "access_token")
	if tok == "" {
		c.block(ctx, now.Add(failBackoff))
		return "", errors.New("magma login: no token in response")
	}
	exp, ok := parseTime(findString(doc, "expired_at", "expires_at", "expire_at"))
	if !ok || !exp.After(now) {
		exp = now.Add(defaultTTL)
	}

	rec, _ := json.Marshal(tokenRecord{Token: tok, ExpiredAt: exp})
	if err := c.Cache.Put(ctx, keyToken, rec, exp, exp); err != nil {
		return "", err
	}
	c.block(ctx, now.Add(loginInterval))
	return tok, nil
}

// Get calls an authorized GET endpoint and returns the decoded JSON.
func (c *Client) Get(ctx context.Context, path string, query url.Values) (any, error) {
	tok, err := c.token(ctx)
	if err != nil {
		return nil, err
	}
	u := c.BaseURL + path
	if len(query) > 0 {
		u += "?" + query.Encode()
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+tok)
	req.Header.Set("Accept", "application/json")

	resp, err := c.HTTP.Do(req)
	if err != nil {
		return nil, fmt.Errorf("magma %s: %w", path, err)
	}
	defer resp.Body.Close()

	switch {
	case resp.StatusCode == http.StatusUnauthorized:
		// Token revoked early: forget it; the next call logs in when allowed.
		c.Cache.Delete(ctx, keyToken)
		return nil, ErrUnauthorized
	case resp.StatusCode >= 300:
		return nil, fmt.Errorf("magma %s: HTTP %d", path, resp.StatusCode)
	}

	dec := json.NewDecoder(io.LimitReader(resp.Body, 8<<20))
	dec.UseNumber()
	var doc any
	if err := dec.Decode(&doc); err != nil {
		return nil, fmt.Errorf("magma %s: bad JSON: %w", path, err)
	}
	return doc, nil
}

func retryAfter(h string, fallback time.Duration) time.Duration {
	if s, err := strconv.Atoi(h); err == nil && s > 0 {
		return time.Duration(s) * time.Second
	}
	if t, err := http.ParseTime(h); err == nil {
		if d := time.Until(t); d > 0 {
			return d
		}
	}
	return fallback
}
