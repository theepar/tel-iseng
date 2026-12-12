import gzip
import tempfile
import unittest
import os

from dataset.errors import (
    CircuitOpen,
    DryRunSkip,
    HttpStatusError,
    NetworkError,
    PolicyRefused,
    RedirectRefused,
    RequestCapReached,
    RetryAfterTooLong,
    RobotsDisallowed,
)
from dataset.http import USER_AGENT, PoliteClient
from dataset.store import Store

from .support import FakeServer, FakeTime


def make_client(store=None, fake=None, **kwargs):
    options = {"min_interval": 0.0, "respect_robots": False, "use_env_proxy": False}
    if fake is not None:
        options["sleep"] = fake.sleep
        options["clock"] = fake.clock
    options.update(kwargs)
    return PoliteClient(store, **options)


class HttpTestCase(unittest.TestCase):
    def setUp(self):
        self.server = FakeServer().start()
        self.addCleanup(self.server.stop)
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dbpath = os.path.join(self.tmp.name, "t.db")

    def store(self):
        store = Store(self.dbpath)
        self.addCleanup(store.close)
        return store

    def url(self, path):
        return self.server.base + path


class TestPoliteness(HttpTestCase):
    def test_user_agent(self):
        self.server.add("/a", (200, {}, b"x"))
        make_client().fetch(self.url("/a"))
        self.assertEqual(self.server.hits("/a")[0]["headers"]["User-Agent"], USER_AGENT)
        self.assertTrue(USER_AGENT.startswith("tel-iseng-dataset/1.0 (disaster preparedness research"))
        self.assertIn("https://tel-iseng.my.id", USER_AGENT)

    def test_interval_respected_real_time(self):
        for name in ("/a", "/b", "/c"):
            self.server.add(name, (200, {}, b"x"))
        client = make_client(min_interval=0.3)
        for name in ("/a", "/b", "/c"):
            client.fetch(self.url(name))
        times = [e["time"] for e in self.server.log]
        self.assertEqual(len(times), 3)
        for earlier, later in zip(times, times[1:]):
            self.assertGreaterEqual(later - earlier, 0.28)

    def test_source_interval_override(self):
        self.server.add("/a", (200, {}, b"x"))
        self.server.add("/b", (200, {}, b"x"))
        fake = FakeTime()
        client = make_client(fake=fake, min_interval=0.0)
        client.fetch(self.url("/a"), min_interval=3.0)
        client.fetch(self.url("/b"), min_interval=3.0)
        self.assertEqual(len(fake.slept), 1)
        self.assertAlmostEqual(fake.slept[0], 3.0, places=3)

    def test_intervals_are_per_host(self):
        other = FakeServer().start()
        self.addCleanup(other.stop)
        self.server.add("/a", (200, {}, b"x"))
        other.add("/a", (200, {}, b"x"))
        fake = FakeTime()
        client = make_client(fake=fake, min_interval=5.0)
        client.fetch(self.url("/a"))
        client.fetch(other.base + "/a")
        self.assertEqual(fake.slept, [])

    def test_retry_after_honoured(self):
        self.server.add("/a", (429, {"Retry-After": "7"}, b""), (200, {}, b"ok"))
        fake = FakeTime()
        response = make_client(fake=fake).fetch(self.url("/a"))
        self.assertEqual(response.body, b"ok")
        self.assertIn(7.0, fake.slept)
        self.assertEqual(len(self.server.hits("/a")), 2)

    def test_retry_after_too_long(self):
        self.server.add("/a", (503, {"Retry-After": "9999"}, b""))
        client = make_client(fake=FakeTime(), max_retry_after=60)
        with self.assertRaises(RetryAfterTooLong):
            client.fetch(self.url("/a"))
        self.assertEqual(len(self.server.hits("/a")), 1)

    def test_backoff_exponential_with_jitter(self):
        self.server.add("/a", (503, {}, b""), (503, {}, b""), (200, {}, b"ok"))
        fake = FakeTime()
        client = make_client(fake=fake, backoff_base=2.0, jitter=lambda: 0.5, breaker_threshold=99)
        self.assertEqual(client.fetch(self.url("/a")).body, b"ok")
        self.assertEqual([s for s in fake.slept if s > 0.1], [2.5, 4.5])

    def test_maximum_three_retries(self):
        self.server.add("/a", (503, {}, b""))
        client = make_client(fake=FakeTime(), breaker_threshold=99)
        with self.assertRaises(HttpStatusError) as ctx:
            client.fetch(self.url("/a"))
        self.assertEqual(ctx.exception.status, 503)
        self.assertEqual(len(self.server.hits("/a")), 4)

    def test_client_error_is_not_retried(self):
        self.server.add("/a", (404, {}, b""))
        with self.assertRaises(HttpStatusError):
            make_client(fake=FakeTime()).fetch(self.url("/a"))
        self.assertEqual(len(self.server.hits("/a")), 1)

    def test_circuit_breaker(self):
        self.server.add("/a", (500, {}, b""))
        self.server.add("/b", (200, {}, b"ok"))
        client = make_client(fake=FakeTime(), breaker_threshold=3)
        with self.assertRaises(CircuitOpen):
            client.fetch(self.url("/a"))
        self.assertEqual(len(self.server.hits()), 3)
        with self.assertRaises(CircuitOpen):
            client.fetch(self.url("/b"))
        self.assertEqual(len(self.server.hits()), 3)
        other = FakeServer().start()
        self.addCleanup(other.stop)
        other.add("/b", (200, {}, b"ok"))
        self.assertEqual(client.fetch(other.base + "/b").body, b"ok")

    def test_success_resets_failures(self):
        self.server.add("/a", (500, {}, b""), (500, {}, b""), (200, {}, b"ok"))
        client = make_client(fake=FakeTime(), breaker_threshold=3)
        self.assertEqual(client.fetch(self.url("/a")).body, b"ok")
        self.assertFalse(client.host_open(self.server.netloc))

    def test_network_error(self):
        client = make_client(fake=FakeTime(), breaker_threshold=99, timeout=1, max_retries=0)
        with self.assertRaises(NetworkError):
            client.fetch("http://127.0.0.1:1/x")

    def test_request_cap(self):
        for name in ("/a", "/b", "/c"):
            self.server.add(name, (200, {}, b"x"))
        client = make_client(max_requests=2)
        client.fetch(self.url("/a"))
        client.fetch(self.url("/b"))
        with self.assertRaises(RequestCapReached):
            client.fetch(self.url("/c"))
        self.assertEqual(len(self.server.hits()), 2)
        self.assertEqual(client.requests_made, 2)

    def test_cap_counts_retries_and_robots(self):
        self.server.add("/robots.txt", (404, {}, b""))
        self.server.add("/a", (503, {}, b""), (200, {}, b"ok"))
        client = make_client(fake=FakeTime(), respect_robots=True, max_requests=2)
        with self.assertRaises(RequestCapReached):
            client.fetch(self.url("/a"))

    def test_gzip_body(self):
        self.server.add("/a", (200, {"Content-Encoding": "gzip"}, gzip.compress(b"hello")))
        self.assertEqual(make_client().fetch(self.url("/a")).body, b"hello")

    def test_body_limit(self):
        from dataset.errors import ResponseTooLarge

        self.server.add("/a", (200, {}, b"x" * 100))
        with self.assertRaises(ResponseTooLarge):
            make_client(max_body_bytes=10).fetch(self.url("/a"))

    def test_dry_run_makes_no_request(self):
        client = make_client(self.store(), dry_run=True)
        with self.assertRaises(DryRunSkip):
            client.fetch(self.url("/a"))
        self.assertEqual(self.server.log, [])
        self.assertEqual(client.planned, [(self.url("/a"), "network")])

    def test_rejects_non_http_scheme(self):
        with self.assertRaises(RedirectRefused):
            make_client().fetch("file:///etc/passwd")


class TestRobots(HttpTestCase):
    def test_disallowed_path_refused_without_request(self):
        self.server.add("/robots.txt", (200, {}, b"User-agent: *\nDisallow: /private/\n"))
        self.server.add("/private/x", (200, {}, b"secret"))
        self.server.add("/public/x", (200, {}, b"ok"))
        client = make_client(respect_robots=True)
        with self.assertRaises(RobotsDisallowed):
            client.fetch(self.url("/private/x"))
        self.assertEqual(client.fetch(self.url("/public/x")).body, b"ok")
        self.assertEqual(self.server.hits("/private/x"), [])

    def test_disallowed_query_path(self):
        self.server.add("/robots.txt", (200, {}, b"User-agent: *\nDisallow: /api/\n"))
        client = make_client(respect_robots=True)
        with self.assertRaises(RobotsDisallowed):
            client.fetch(self.url("/api/status"), {"a": 1})

    def test_robots_cached_per_host(self):
        self.server.add("/robots.txt", (200, {}, b"User-agent: *\nDisallow:\n"))
        self.server.add("/a", (200, {}, b"x"))
        self.server.add("/b", (200, {}, b"x"))
        client = make_client(respect_robots=True)
        client.fetch(self.url("/a"))
        client.fetch(self.url("/b"))
        self.assertEqual(len(self.server.hits("/robots.txt")), 1)

    def test_robots_persisted_between_runs(self):
        self.server.add("/robots.txt", (200, {}, b"User-agent: *\nDisallow:\n"))
        self.server.add("/a", (200, {}, b"x"))
        make_client(self.store(), respect_robots=True).fetch(self.url("/a"))
        make_client(self.store(), respect_robots=True).fetch(self.url("/a"))
        self.assertEqual(len(self.server.hits("/robots.txt")), 1)

    def test_missing_robots_allows(self):
        self.server.add("/a", (200, {}, b"x"))
        self.assertEqual(make_client(respect_robots=True).fetch(self.url("/a")).body, b"x")

    def test_forbidden_robots_denies_all(self):
        self.server.add("/robots.txt", (403, {}, b""))
        self.server.add("/a", (200, {}, b"x"))
        with self.assertRaises(RobotsDisallowed):
            make_client(respect_robots=True).fetch(self.url("/a"))

    def test_server_error_robots_denies_all(self):
        self.server.add("/robots.txt", (500, {}, b""))
        self.server.add("/a", (200, {}, b"x"))
        with self.assertRaises(RobotsDisallowed):
            make_client(fake=FakeTime(), respect_robots=True, breaker_threshold=99).fetch(self.url("/a"))
        self.assertEqual(self.server.hits("/a"), [])

    def test_empty_robots_denies_all(self):
        self.server.add("/robots.txt", (200, {}, b""))
        self.server.add("/a", (200, {}, b"x"))
        with self.assertRaises(RobotsDisallowed):
            make_client(respect_robots=True).fetch(self.url("/a"))

    def test_crawl_delay_raises_interval(self):
        self.server.add("/robots.txt", (200, {}, b"User-agent: *\nCrawl-delay: 5\n"))
        self.server.add("/a", (200, {}, b"x"))
        self.server.add("/b", (200, {}, b"x"))
        fake = FakeTime()
        client = make_client(fake=fake, respect_robots=True, min_interval=1.0)
        client.fetch(self.url("/a"))
        client.fetch(self.url("/b"))
        self.assertTrue(any(abs(s - 5.0) < 0.01 for s in fake.slept))

    def test_ai_train_no_refused(self):
        self.server.add("/robots.txt", (200, {}, b"User-agent: *\nContent-Signal: search=yes, ai-train=no\nAllow: /\n"))
        self.server.add("/a", (200, {}, b"x"))
        with self.assertRaises(PolicyRefused):
            make_client(respect_robots=True).fetch(self.url("/a"))
        self.assertEqual(self.server.hits("/a"), [])

    def test_specific_agent_group(self):
        body = b"User-agent: tel-iseng-dataset\nDisallow: /\n\nUser-agent: *\nAllow: /\n"
        self.server.add("/robots.txt", (200, {}, body))
        with self.assertRaises(RobotsDisallowed):
            make_client(respect_robots=True).fetch(self.url("/a"))


class TestCache(HttpTestCase):
    def test_fresh_cache_hits_no_network(self):
        self.server.add("/a", (200, {}, b"payload"))
        store = self.store()
        first = make_client(store).fetch(self.url("/a"), ttl=3600)
        second = make_client(store).fetch(self.url("/a"), ttl=3600)
        self.assertFalse(first.from_cache)
        self.assertTrue(second.from_cache)
        self.assertEqual(second.body, b"payload")
        self.assertEqual(len(self.server.hits("/a")), 1)

    def test_conditional_get_etag_304(self):
        def route(handler):
            if handler.headers.get("If-None-Match") == '"v1"':
                return 304, {"ETag": '"v1"'}, b""
            return 200, {"ETag": '"v1"', "Last-Modified": "Wed, 01 Jan 2025 00:00:00 GMT"}, b"payload"

        self.server.add("/a", route)
        store = self.store()
        make_client(store).fetch(self.url("/a"), ttl=0)
        again = make_client(store).fetch(self.url("/a"), ttl=0)
        self.assertTrue(again.not_modified)
        self.assertTrue(again.from_cache)
        self.assertEqual(again.body, b"payload")
        hits = self.server.hits("/a")
        self.assertEqual(len(hits), 2)
        self.assertEqual(hits[1]["headers"]["If-None-Match"], '"v1"')
        self.assertEqual(hits[1]["headers"]["If-Modified-Since"], "Wed, 01 Jan 2025 00:00:00 GMT")
        self.assertEqual(store.count("raw_fetch"), 1)

    def test_conditional_get_last_modified_only(self):
        stamp = "Wed, 01 Jan 2025 00:00:00 GMT"

        def route(handler):
            if handler.headers.get("If-Modified-Since") == stamp:
                return 304, {}, b""
            return 200, {"Last-Modified": stamp}, b"payload"

        self.server.add("/a", route)
        store = self.store()
        make_client(store).fetch(self.url("/a"), ttl=0)
        self.assertTrue(make_client(store).fetch(self.url("/a"), ttl=0).not_modified)

    def test_changed_body_new_row_reverted_body_deduped(self):
        self.server.add("/a", (200, {}, b"one"), (200, {}, b"two"), (200, {}, b"one"))
        store = self.store()
        for _ in range(3):
            make_client(store).fetch(self.url("/a"), ttl=0)
        self.assertEqual(store.count("raw_fetch"), 2)
        self.assertEqual(store.latest_fetch(self.url("/a"))["body"], b"one")

    def test_ttl_override_forces_revalidation(self):
        self.server.add("/a", (200, {}, b"x"))
        store = self.store()
        make_client(store).fetch(self.url("/a"), ttl=3600)
        make_client(store, ttl_override=0).fetch(self.url("/a"), ttl=3600)
        self.assertEqual(len(self.server.hits("/a")), 2)

    def test_failed_response_not_cached(self):
        self.server.add("/a", (404, {}, b""))
        store = self.store()
        with self.assertRaises(HttpStatusError):
            make_client(store).fetch(self.url("/a"))
        self.assertEqual(store.count("raw_fetch"), 0)


class TestRedirects(HttpTestCase):
    def test_cross_host_redirect_logged_when_allowed(self):
        other = FakeServer().start()
        self.addCleanup(other.stop)
        other.add("/final", (200, {}, b"done"))
        self.server.add("/start", (302, {"Location": other.base + "/final"}, b""))
        client = make_client(allowed_redirect_hosts=[other.netloc])
        response = client.fetch(self.url("/start"))
        self.assertEqual(response.body, b"done")
        self.assertEqual(client.redirect_log, [(self.url("/start"), other.base + "/final", "allowed")])

    def test_redirect_target_checked_against_robots(self):
        other = FakeServer().start()
        self.addCleanup(other.stop)
        other.add("/robots.txt", (200, {}, b"User-agent: *\nDisallow: /final\n"))
        other.add("/final", (200, {}, b"done"))
        self.server.add("/start", (302, {"Location": other.base + "/final"}, b""))
        client = make_client(respect_robots=True, allowed_redirect_hosts=[other.netloc])
        with self.assertRaises(RobotsDisallowed):
            client.fetch(self.url("/start"))
        self.assertEqual(other.hits("/final"), [])

    def test_redirect_loop_refused(self):
        self.server.add("/a", (302, {"Location": "/b"}, b""))
        self.server.add("/b", (302, {"Location": "/a"}, b""))
        with self.assertRaises(RedirectRefused):
            make_client().fetch(self.url("/a"))

    def test_same_host_redirect_followed(self):
        self.server.add("/a", (301, {"Location": "/b"}, b""))
        self.server.add("/b", (200, {}, b"ok"))
        client = make_client()
        self.assertEqual(client.fetch(self.url("/a")).body, b"ok")
        self.assertEqual(client.redirect_log, [])


if __name__ == "__main__":
    unittest.main()
