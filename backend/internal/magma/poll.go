package magma

import (
	"context"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/alerts"
)

func DiffAlerts(prev, next *Status) []alerts.Alert {
	if prev == nil || next == nil {
		return nil
	}
	var out []alerts.Alert

	before := map[string]int{}
	for _, v := range prev.VolcanoLevels {
		before[v.Code] = v.Level
	}
	for _, v := range next.VolcanoLevels {
		old, seen := before[v.Code]
		if !seen && len(prev.VolcanoLevels) > 0 {
			old = 1
		}
		if v.Level > old && old > 0 {
			out = append(out, alerts.Alert{
				Kind: "volcano_level", Code: v.Code, Name: v.Name, From: old, To: v.Level,
				RadiusKm: v.DangerRadiusKm, Lat: v.Lat, Lng: v.Lng,
			})
		}
	}

	if e := next.LatestEruption; e != nil && e.ID != "" && (prev.LatestEruption == nil || prev.LatestEruption.ID != e.ID) {
		out = append(out, alerts.Alert{Kind: "eruption", Code: e.Code, Lat: e.Lat, Lng: e.Lng})
	}
	if q := next.LatestEarthquake; q != nil && q.ID != "" && (prev.LatestEarthquake == nil || prev.LatestEarthquake.ID != q.ID) {
		out = append(out, alerts.Alert{Kind: "earthquake", Magnitude: q.Magnitude, Tsunami: q.BerpotensiTsunami, Lat: q.Lat, Lng: q.Lng})
	}
	if g := next.LatestGroundMovement; g != nil && g.ID != "" && (prev.LatestGroundMovement == nil || prev.LatestGroundMovement.ID != g.ID) {
		out = append(out, alerts.Alert{Kind: "ground_movement", Name: g.KabupatenKota, Lat: g.Lat, Lng: g.Lng})
	}
	return out
}

func (a *Aggregator) PollOnce(ctx context.Context, store *alerts.Store) error {
	prev := a.Previous(ctx)
	next, err := a.refresh(ctx)
	if err != nil || next == nil {
		return err
	}
	for _, al := range DiffAlerts(prev, next) {
		if _, err := store.Add(ctx, al); err != nil {
			return err
		}
		a.Log.Info("alert", "kind", al.Kind, "code", al.Code)
	}
	return nil
}

func (a *Aggregator) Poll(ctx context.Context, every time.Duration, store *alerts.Store) {
	t := time.NewTicker(every)
	defer t.Stop()
	go a.pollMap(ctx, every)
	go a.pollFeeds(ctx, every)
	for {
		if err := a.PollOnce(ctx, store); err != nil {
			a.Log.Warn("magma poll", "err", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

func (a *Aggregator) pollFeeds(ctx context.Context, every time.Duration) {
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		if err := a.RefreshFeeds(ctx); err != nil {
			a.Log.Warn("magma feeds", "err", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

func (a *Aggregator) pollMap(ctx context.Context, every time.Duration) {
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		if err := a.RefreshMap(ctx); err != nil {
			a.Log.Warn("magma map", "err", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}
