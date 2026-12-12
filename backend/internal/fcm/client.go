package fcm

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"time"

	"golang.org/x/oauth2"
	"golang.org/x/oauth2/google"
)

const messagingScope = "https://www.googleapis.com/auth/firebase.messaging"

type Client struct {
	http     *http.Client
	endpoint string
}

func New(ctx context.Context, project string) (*Client, error) {
	authCtx := context.WithValue(ctx, oauth2.HTTPClient, &http.Client{Timeout: 8 * time.Second})
	credentials, err := google.FindDefaultCredentials(authCtx, messagingScope)
	if err != nil {
		return nil, fmt.Errorf("load Google application default credentials: %w", err)
	}
	client := oauth2.NewClient(authCtx, credentials.TokenSource)
	client.Timeout = 10 * time.Second
	return &Client{
		http:     client,
		endpoint: "https://fcm.googleapis.com/v1/projects/" + url.PathEscape(project) + "/messages:send",
	}, nil
}

type message struct {
	Topic   string            `json:"topic"`
	Data    map[string]string `json:"data"`
	Android androidConfig     `json:"android"`
}

type androidConfig struct {
	Priority    string `json:"priority"`
	TTL         string `json:"ttl"`
	CollapseKey string `json:"collapse_key"`
}

func (c *Client) Wake(ctx context.Context, topic string, ttl time.Duration) (time.Duration, error) {
	body, err := json.Marshal(struct {
		Message message `json:"message"`
	}{message{
		Topic: topic,
		Data:  map[string]string{"type": "alert"},
		Android: androidConfig{
			Priority:    "HIGH",
			TTL:         strconv.FormatInt(int64(ttl.Round(time.Second)/time.Second), 10) + "s",
			CollapseKey: "alert-sync",
		},
	}})
	if err != nil {
		return 0, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.endpoint, bytes.NewReader(body))
	if err != nil {
		return 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.http.Do(req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
	if resp.StatusCode == http.StatusOK {
		return 0, nil
	}
	retry := resp.Header.Get("Retry-After")
	var delay time.Duration
	if seconds, err := strconv.Atoi(retry); err == nil {
		delay = time.Duration(seconds) * time.Second
	} else if date, err := http.ParseTime(retry); err == nil {
		delay = time.Until(date)
	}
	return delay, fmt.Errorf("FCM HTTP v1 returned %s", resp.Status)
}
