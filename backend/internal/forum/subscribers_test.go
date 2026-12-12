package forum

import "testing"

func TestSubscribersCountsOpenSubscriptions(t *testing.T) {
	e := newEnv(t, posko("p1", "Posko Satu"))
	e.refresh()
	if n := e.s.Subscribers(); n != 0 {
		t.Fatalf("expected none, got %d", n)
	}
	forumID := e.list(t, 0).Items[0].ID
	a, err := e.s.Subscribe(forumID)
	if err != nil {
		t.Fatal(err)
	}
	b, err := e.s.Subscribe(forumID)
	if err != nil {
		t.Fatal(err)
	}
	if n := e.s.Subscribers(); n != 2 {
		t.Fatalf("expected 2, got %d", n)
	}
	a.Cancel()
	b.Cancel()
	if n := e.s.Subscribers(); n != 0 {
		t.Fatalf("expected 0 after cancel, got %d", n)
	}
}
