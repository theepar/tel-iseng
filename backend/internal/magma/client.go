package magma

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

const (
	keyToken      = "token"
	keyLoginBlock = "login_block"
	keyDataSlot   = "data_slot"
	keyDataBlock  = "data_block"

	loginPath     = "/api/login/stakeholder"
	loginInterval = time.Hour
	dataInterval  = 5 * time.Second
	dataBackoff   = time.Minute
)

var (
	ErrLoginBlocked = errors.New("magma: login blocked by rate limit")
	ErrUnauthorized = errors.New("magma: unauthorized")
	ErrDataBlocked  = errors.New("magma: data requests blocked by rate limit")
)

type Client struct {
	BaseURL   string
	AppID     string
	SecretKey string
	HTTP      *http.Client
	Cache     *Cache
	Now       func() time.Time

	wait func(context.Context, time.Duration) error
	slot chan struct{}
}

func NewClient(baseURL, appID, secret string, cache *Cache) *Client {
	return &Client{
		BaseURL:   baseURL,
		AppID:     appID,
		SecretKey: secret,
		HTTP: &http.Client{
			Timeout: 20 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return http.ErrUseLastResponse
			},
		},
		Cache: cache,
		Now:   time.Now,
		wait:  waitFor,
		slot:  make(chan struct{}, 1),
	}
}

type tokenRecord struct {
	Token     string    `json:"token"`
	ExpiredAt time.Time `json:"expired_at"`
}

func (c *Client) token(ctx context.Context) (string, error) {
	if e, err := c.Cache.Get(ctx, keyToken); err != nil {
		return "", err
	} else if e != nil {
		var rec tokenRecord
		if json.Unmarshal(e.Value, &rec) == nil && rec.Token != "" && c.Now().Before(rec.ExpiredAt) {
			return rec.Token, nil
		}
	}
	if c.AppID == "" || c.SecretKey == "" {
		return "", ErrUnauthorized
	}
	if allowed, err := c.Cache.reserve(ctx, keyLoginBlock, loginInterval); err != nil {
		return "", err
	} else if !allowed {
		return "", ErrLoginBlocked
	}
	return c.login(ctx)
}

func (c *Client) block(ctx context.Context, key, retryHeader string, fallback time.Duration) error {
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 5*time.Second)
	defer cancel()
	now := c.Now()
	return c.Cache.extend(ctx, key, now.Add(retryAfter(retryHeader, now, fallback)))
}

func (c *Client) login(ctx context.Context) (string, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.BaseURL+loginPath, nil)
	if err != nil {
		return "", err
	}
	req.URL.RawQuery = url.Values{"app_id": {c.AppID}, "secret_key": {c.SecretKey}}.Encode()
	req.Header.Set("Accept", "application/json")

	resp, err := c.HTTP.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return "", ctx.Err()
		}
		return "", errors.New("magma login: request failed")
	}
	defer resp.Body.Close()

	switch {
	case resp.StatusCode == http.StatusTooManyRequests:
		if err := c.block(ctx, keyLoginBlock, resp.Header.Get("Retry-After"), loginInterval); err != nil {
			return "", err
		}
		return "", ErrLoginBlocked
	case resp.StatusCode >= 300:
		return "", fmt.Errorf("magma login: HTTP %d", resp.StatusCode)
	}

	var doc any
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&doc); err != nil {
		return "", errors.New("magma login: invalid JSON")
	}
	tok := findString(doc, "token", "access_token")
	if tok == "" {
		return "", errors.New("magma login: no token in response")
	}

	claims := readTokenTimes(tok)
	exp := time.Unix(claims.Expires, 0)
	if claims.Expires == 0 {
		exp = loginExpiry(findString(doc, "expired_at", "expires_at", "expire_at"))
	}
	if !exp.After(c.Now()) {
		return "", errors.New("magma login: missing or expired token expiry")
	}
	return tok, c.Cache.storeToken(ctx, tok, exp)
}

func loginExpiry(date string) time.Time {
	if exp, err := time.Parse(time.RFC3339, date); err == nil {
		return exp
	}
	for _, layout := range []string{time.DateTime, time.DateOnly} {
		if day, err := time.Parse(layout, date); err == nil {
			// A MAGMA expiry date without timezone includes that full UTC day.
			return day.Truncate(24*time.Hour).AddDate(0, 0, 1)
		}
	}
	return time.Time{}
}

type tokenTimes struct {
	Expires int64 `json:"exp"`
	Issued  int64 `json:"iat"`
}

func readTokenTimes(token string) tokenTimes {
	parts := strings.Split(token, ".")
	if len(parts) != 3 || parts[0] == "" || parts[2] == "" {
		return tokenTimes{}
	}
	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return tokenTimes{}
	}
	var times tokenTimes
	if json.Unmarshal(payload, &times) != nil {
		return tokenTimes{}
	}
	return times
}

func (c *Cache) storeToken(ctx context.Context, token string, expires time.Time) error {
	rec, err := json.Marshal(tokenRecord{Token: token, ExpiredAt: expires})
	if err != nil {
		return err
	}
	return c.Put(ctx, keyToken, rec, expires, expires)
}

func (c *Cache) ImportToken(ctx context.Context, token string) error {
	token = strings.TrimSpace(token)
	times := readTokenTimes(token)
	now := c.Now()
	expires := time.Unix(times.Expires, 0)
	if strings.ContainsAny(token, " \t\r\n") || !expires.After(now) {
		return errors.New("expected an unexpired MAGMA bearer token")
	}
	issued := time.Unix(times.Issued, 0)
	if times.Issued <= 0 || issued.After(now) {
		issued = now
	}
	if until := issued.Add(loginInterval); until.After(now) {
		if err := c.extend(ctx, keyLoginBlock, until); err != nil {
			return err
		}
	}
	return c.storeToken(ctx, token, expires)
}

func (c *Client) Get(ctx context.Context, path string, query url.Values) (any, error) {
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case c.slot <- struct{}{}:
		defer func() { <-c.slot }()
	}

	if blocked, err := c.Cache.Get(ctx, keyDataBlock); err != nil {
		return nil, err
	} else if blocked != nil {
		return nil, ErrDataBlocked
	}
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
	if err := c.waitForDataSlot(ctx); err != nil {
		return nil, err
	}
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return nil, fmt.Errorf("magma %s: %w", path, err)
	}
	defer resp.Body.Close()

	switch {
	case resp.StatusCode == http.StatusUnauthorized:
		if err := c.Cache.Delete(ctx, keyToken); err != nil {
			return nil, err
		}
		return nil, ErrUnauthorized
	case resp.StatusCode == http.StatusTooManyRequests:
		if err := c.block(ctx, keyDataBlock, resp.Header.Get("Retry-After"), dataBackoff); err != nil {
			return nil, err
		}
		return nil, ErrDataBlocked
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

func (c *Client) waitForDataSlot(ctx context.Context) error {
	for {
		if blocked, err := c.Cache.Get(ctx, keyDataBlock); err != nil {
			return err
		} else if blocked != nil {
			return ErrDataBlocked
		}
		allowed, err := c.Cache.reserve(ctx, keyDataSlot, dataInterval)
		if err != nil || allowed {
			return err
		}
		entry, err := c.Cache.Get(ctx, keyDataSlot)
		if err != nil {
			return err
		}
		if entry != nil {
			if err := c.wait(ctx, entry.FreshUntil.Sub(c.Now())); err != nil {
				return err
			}
		}
	}
}

func waitFor(ctx context.Context, delay time.Duration) error {
	timer := time.NewTimer(delay)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-timer.C:
		return nil
	}
}

func retryAfter(h string, now time.Time, fallback time.Duration) time.Duration {
	if s, err := strconv.ParseInt(h, 10, 32); err == nil && s > 0 {
		return time.Duration(s) * time.Second
	}
	if t, err := http.ParseTime(h); err == nil {
		if d := t.Sub(now); d > 0 {
			return d
		}
	}
	return fallback
}
