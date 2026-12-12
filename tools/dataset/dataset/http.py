import json
import logging
import os
import random
import re
import time
import urllib.error
import urllib.parse
import urllib.request
import zlib
from email.utils import parsedate_to_datetime
from urllib.robotparser import RobotFileParser

from .errors import (
    CircuitOpen,
    DryRunSkip,
    HostBlocked,
    HostDenied,
    HttpStatusError,
    NetworkError,
    OfflineMiss,
    PolicyRefused,
    RedirectRefused,
    RequestCapReached,
    ResponseTooLarge,
    RetryAfterTooLong,
    RobotsDisallowed,
)
from .sources import BLOCKED_HOSTS
from .util import parse_iso

DEFAULT_USER_AGENT = "tel-iseng-dataset/1.0 (disaster preparedness research; +https://tel-iseng.my.id)"
USER_AGENT_ENV = "DATASET_USER_AGENT"


def resolve_user_agent():
    value = (os.environ.get(USER_AGENT_ENV) or "").strip()
    if value and value.isprintable() and "tel-iseng" in value.lower():
        return value
    return DEFAULT_USER_AGENT


USER_AGENT = resolve_user_agent()
DEFAULT_MIN_INTERVAL = 2.0
HARD_MAX_RETRIES = 3
REDIRECT_CODES = (301, 302, 303, 307, 308)
ROBOTS_TTL = 86400.0
BREAKER_COOLDOWN = 900.0

log = logging.getLogger("dataset.http")


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Response:
    def __init__(self, url, status, headers, body, from_cache=False, not_modified=False, sha256=None, fetched_at=None):
        self.url = url
        self.status = status
        self.headers = headers
        self.body = body
        self.from_cache = from_cache
        self.not_modified = not_modified
        self.sha256 = sha256
        self.fetched_at = fetched_at

    def text(self, encoding="utf-8"):
        return self.body.decode(encoding, errors="replace")

    def json(self):
        return json.loads(self.body.decode("utf-8"))


class _Robots:
    def __init__(self, parser=None, allow_all=False, deny_all=False, crawl_delay=None, ai_train_no=False):
        self.parser = parser
        self.allow_all = allow_all
        self.deny_all = deny_all
        self.crawl_delay = crawl_delay
        self.ai_train_no = ai_train_no

    def allowed(self, user_agent, url):
        if self.deny_all:
            return False
        if self.allow_all or self.parser is None:
            return True
        return self.parser.can_fetch(user_agent, url)


def _parse_retry_after(value, now_epoch):
    if not value:
        return None
    value = value.strip()
    if re.fullmatch(r"\d+", value):
        return float(value)
    try:
        when = parsedate_to_datetime(value)
    except (TypeError, ValueError):
        return None
    return max(0.0, when.timestamp() - now_epoch)


class PoliteClient:
    def __init__(
        self,
        store=None,
        user_agent=USER_AGENT,
        min_interval=DEFAULT_MIN_INTERVAL,
        max_requests=None,
        timeout=30.0,
        max_retries=HARD_MAX_RETRIES,
        backoff_base=2.0,
        backoff_cap=60.0,
        max_retry_after=300.0,
        breaker_threshold=3,
        max_body_bytes=64 * 1024 * 1024,
        respect_robots=True,
        refuse_ai_train=True,
        use_env_proxy=True,
        dry_run=False,
        cache_ttl=86400.0,
        ttl_override=None,
        max_redirects=3,
        blocked_hosts=BLOCKED_HOSTS,
        allow_hosts=(),
        allowed_redirect_hosts=(),
        breaker_cooldown=BREAKER_COOLDOWN,
        offline=False,
        sleep=time.sleep,
        clock=time.monotonic,
        jitter=random.random,
    ):
        self.store = store
        self.user_agent = user_agent
        self.min_interval = float(min_interval)
        self.max_requests = max_requests
        self.timeout = timeout
        self.max_retries = min(int(max_retries), HARD_MAX_RETRIES)
        self.backoff_base = backoff_base
        self.backoff_cap = backoff_cap
        self.max_retry_after = max_retry_after
        self.breaker_threshold = breaker_threshold
        self.max_body_bytes = max_body_bytes
        self.respect_robots = respect_robots
        self.refuse_ai_train = refuse_ai_train
        self.dry_run = dry_run
        self.cache_ttl = cache_ttl
        self.ttl_override = ttl_override
        self.max_redirects = max_redirects
        self.blocked_hosts = frozenset(h.lower() for h in blocked_hosts)
        self.allow_hosts = frozenset(h.lower() for h in allow_hosts)
        self.allowed_redirect_hosts = frozenset(h.lower() for h in allowed_redirect_hosts)
        self.breaker_cooldown = float(breaker_cooldown)
        self.offline = offline
        self._sleep = sleep
        self._clock = clock
        self._jitter = jitter
        handlers = [_NoRedirect()]
        if not use_env_proxy:
            handlers.append(urllib.request.ProxyHandler({}))
        self._opener = urllib.request.build_opener(*handlers)
        self.requests_made = 0
        self.planned = []
        self.redirect_log = []
        self._last_end = {}
        self._blocked_until = {}
        self._failures = {}
        self._open = set()
        self._robots = {}

    def host_open(self, host):
        return host in self._open

    def _now_epoch(self):
        if self.store is not None:
            return self.store.epoch()
        return time.time()

    def _interval_for(self, host, override=None):
        base = self.min_interval
        if override:
            base = max(base, float(override))
        robots = None
        for key, value in self._robots.items():
            if key[1] == host:
                robots = value
        if robots is not None and robots.crawl_delay:
            base = max(base, float(robots.crawl_delay))
        return base

    def _persisted_wait(self, host, interval):
        if self.store is None:
            return 0.0
        state = self.store.host_state(host)
        if state is None or state["last_end"] is None:
            return 0.0
        wait = state["last_end"] + interval - self._now_epoch()
        return min(max(wait, 0.0), interval)

    def _wait_turn(self, host, interval):
        last = self._last_end.get(host)
        if last is not None:
            wait = last + interval - self._clock()
        else:
            wait = self._persisted_wait(host, interval)
        if wait > 0:
            self._sleep(wait)

    def _mark_end(self, host):
        self._last_end[host] = self._clock()
        if self.store is not None:
            self.store.record_request_end(host, self._now_epoch())

    def _block(self, host, seconds, reason):
        self._blocked_until[host] = self._clock() + seconds
        if self.store is not None:
            self.store.block_host(host, self._now_epoch() + seconds, reason)

    def _check_breaker(self, host):
        if host in self._open:
            raise CircuitOpen("circuit open for %s after %d consecutive failures" % (host, self.breaker_threshold))
        until = self._blocked_until.get(host)
        if until is not None and until > self._clock():
            raise HostBlocked("%s is blocked for another %.0f s" % (host, until - self._clock()))
        if self.store is not None:
            state = self.store.host_state(host)
            if state is not None and state["blocked_until"]:
                remaining = state["blocked_until"] - self._now_epoch()
                if remaining > 0:
                    raise HostBlocked(
                        "%s is blocked for another %.0f s (%s)" % (host, remaining, state["reason"] or "earlier run")
                    )

    def _record_failure(self, host):
        count = self._failures.get(host, 0) + 1
        self._failures[host] = count
        if count >= self.breaker_threshold:
            if host not in self._open:
                log.error("circuit breaker opened for %s", host)
                self._block(host, self.breaker_cooldown, "circuit breaker")
            self._open.add(host)

    def _record_success(self, host):
        self._failures[host] = 0

    def _send(self, url, headers, override):
        host = urllib.parse.urlsplit(url).netloc
        if self.max_requests is not None and self.requests_made >= self.max_requests:
            raise RequestCapReached("request cap %d reached" % self.max_requests)
        self._wait_turn(host, self._interval_for(host, override))
        self.requests_made += 1
        request = urllib.request.Request(url, headers=headers, method="GET")
        log.info("GET %s", url)
        try:
            try:
                with self._opener.open(request, timeout=self.timeout) as resp:
                    status = resp.status
                    resp_headers = {k.lower(): v for k, v in resp.headers.items()}
                    body = resp.read(self.max_body_bytes + 1)
            except urllib.error.HTTPError as err:
                status = err.code
                resp_headers = {k.lower(): v for k, v in err.headers.items()}
                try:
                    body = err.read(self.max_body_bytes + 1)
                except OSError:
                    body = b""
                finally:
                    err.close()
            except (urllib.error.URLError, OSError, TimeoutError) as err:
                raise NetworkError("%s: %s" % (url, err)) from err
        finally:
            self._mark_end(host)
        if len(body) > self.max_body_bytes:
            raise ResponseTooLarge("%s exceeds %d bytes" % (url, self.max_body_bytes))
        if body and resp_headers.get("content-encoding", "").lower() == "gzip":
            decoder = zlib.decompressobj(wbits=31)
            try:
                inflated = decoder.decompress(body, self.max_body_bytes + 1)
            except zlib.error as err:
                raise NetworkError("bad gzip body from %s" % url) from err
            if len(inflated) > self.max_body_bytes or decoder.unconsumed_tail:
                raise ResponseTooLarge("%s inflates beyond %d bytes" % (url, self.max_body_bytes))
            if not decoder.eof:
                raise NetworkError("truncated gzip body from %s" % url)
            body = inflated
        return status, resp_headers, body

    def _attempt_loop(self, url, headers, override):
        host = urllib.parse.urlsplit(url).netloc
        attempt = 0
        while True:
            self._check_breaker(host)
            retry_after = None
            failure = None
            try:
                status, resp_headers, body = self._send(url, headers, override)
            except NetworkError as err:
                failure = err
            else:
                if status == 429 or status >= 500:
                    failure = HttpStatusError(status, url)
                    retry_after = _parse_retry_after(resp_headers.get("retry-after"), self._now_epoch())
                else:
                    self._record_success(host)
                    return status, resp_headers, body
            self._record_failure(host)
            if host in self._open:
                raise CircuitOpen("circuit open for %s: %s" % (host, failure)) from failure
            if attempt >= self.max_retries:
                raise failure
            if retry_after is not None:
                if retry_after > self.max_retry_after:
                    self._block(host, retry_after, "retry-after %.0f s" % retry_after)
                    raise RetryAfterTooLong("%s asked to wait %.0f s" % (host, retry_after))
                delay = retry_after
            else:
                delay = min(self.backoff_cap, self.backoff_base * (2 ** attempt) + self._jitter())
            log.warning("retry %d for %s in %.1f s (%s)", attempt + 1, url, delay, failure)
            self._sleep(delay)
            attempt += 1

    def _check_denied(self, url):
        host = (urllib.parse.urlsplit(url).hostname or "").lower()
        if host in self.blocked_hosts and host not in self.allow_hosts:
            raise HostDenied("%s is on the blocked host list" % host)

    def _redirect_allowed(self, target_parts):
        host = (target_parts.hostname or "").lower()
        return host in self.allowed_redirect_hosts or target_parts.netloc.lower() in self.allowed_redirect_hosts

    def _get(self, url, headers, override, check_robots=True):
        hops = 0
        while True:
            parts = urllib.parse.urlsplit(url)
            if parts.scheme not in ("http", "https") or not parts.netloc:
                raise RedirectRefused("unsupported URL %s" % url)
            self._check_denied(url)
            if check_robots:
                self._check_robots(url)
            status, resp_headers, body = self._attempt_loop(url, headers, override)
            if status not in REDIRECT_CODES:
                return status, resp_headers, body, url
            location = resp_headers.get("location")
            if not location:
                raise HttpStatusError(status, url)
            hops += 1
            if hops > self.max_redirects:
                raise RedirectRefused("too many redirects from %s" % url)
            target = urllib.parse.urljoin(url, location)
            target_parts = urllib.parse.urlsplit(target)
            if parts.scheme == "https" and target_parts.scheme != "https":
                raise RedirectRefused("refusing https to http redirect %s -> %s" % (url, target))
            if target_parts.netloc != parts.netloc:
                if not self._redirect_allowed(target_parts):
                    self.redirect_log.append((url, target, "refused"))
                    log.warning("refused cross-host redirect %s -> %s", url, target)
                    raise RedirectRefused("refusing cross-host redirect %s -> %s" % (url, target))
                log.warning("allowed cross-host redirect %s -> %s", url, target)
                self.redirect_log.append((url, target, "allowed"))
            url = target
            headers = {k: v for k, v in headers.items() if k.lower() not in ("if-none-match", "if-modified-since")}

    def _check_robots(self, url):
        if not self.respect_robots:
            return
        parts = urllib.parse.urlsplit(url)
        key = (parts.scheme, parts.netloc)
        robots = self._robots.get(key)
        if robots is None:
            robots = self._load_robots(parts.scheme, parts.netloc)
            self._robots[key] = robots
        if self.refuse_ai_train and robots.ai_train_no:
            raise PolicyRefused("%s robots.txt reserves ai-train=no" % parts.netloc)
        if not robots.allowed(self.user_agent, url):
            raise RobotsDisallowed("robots.txt of %s disallows %s" % (parts.netloc, parts.path or "/"))

    def _load_robots(self, scheme, netloc):
        url = "%s://%s/robots.txt" % (scheme, netloc)
        try:
            response = self._fetch_cached(url, source="robots", ttl=ROBOTS_TTL, check_robots=False, headers=None, override=None)
        except HttpStatusError as err:
            if err.status in (401, 403):
                log.warning("robots.txt of %s is %s, treating as disallow all", netloc, err.status)
                return _Robots(deny_all=True)
            if err.status in (404, 410):
                return _Robots(allow_all=True)
            log.warning("robots.txt of %s unavailable (%s), treating as disallow all", netloc, err.status)
            return _Robots(deny_all=True)
        except NetworkError:
            log.warning("robots.txt of %s unreachable, treating as disallow all", netloc)
            return _Robots(deny_all=True)
        if response.status != 200:
            log.warning("robots.txt of %s answered %s, treating as disallow all", netloc, response.status)
            return _Robots(deny_all=True)
        text = response.text()
        if not text.strip():
            log.warning("robots.txt of %s is empty or unreadable, treating as disallow all", netloc)
            return _Robots(deny_all=True)
        parser = RobotFileParser()
        parser.parse(text.splitlines())
        delay = parser.crawl_delay(self.user_agent)
        ai_train_no = re.search(r"^\s*content-signal\s*:.*ai-train\s*=\s*no", text, re.I | re.M) is not None
        return _Robots(parser=parser, crawl_delay=float(delay) if delay else None, ai_train_no=ai_train_no)

    def _build_url(self, url, params):
        if not params:
            return url
        query = urllib.parse.urlencode(params)
        joiner = "&" if "?" in url else "?"
        return url + joiner + query

    def _request_headers(self, extra=None):
        headers = {
            "User-Agent": self.user_agent,
            "Accept": "application/json, text/plain, */*",
            "Accept-Encoding": "gzip",
        }
        if extra:
            headers.update(extra)
        return headers

    def _cached_response(self, row, not_modified=False):
        return Response(
            row["url"],
            row["status"],
            {"etag": row["etag"] or "", "last-modified": row["last_modified"] or ""},
            row["body"],
            from_cache=True,
            not_modified=not_modified,
            sha256=row["sha256"],
            fetched_at=row["fetched_at"],
        )

    def _fetch_cached(self, url, source, ttl, check_robots, headers, override, force=False):
        if self.ttl_override is not None:
            ttl = self.ttl_override
        cached = self.store.latest_fetch(url) if self.store is not None else None
        if self.offline:
            if cached is None:
                raise OfflineMiss("offline mode and no cached response for %s" % url)
            return self._cached_response(cached)
        if cached is not None and not force:
            age = self.store.epoch() - parse_iso(cached["fetched_at"])
            if age < ttl:
                return self._cached_response(cached)
        request_headers = self._request_headers(headers)
        if cached is not None:
            if cached["etag"]:
                request_headers["If-None-Match"] = cached["etag"]
            if cached["last_modified"]:
                request_headers["If-Modified-Since"] = cached["last_modified"]
        status, resp_headers, body, final_url = self._get(url, request_headers, override, check_robots=check_robots)
        if status == 304:
            if cached is None:
                raise HttpStatusError(status, url)
            self.store.touch_fetch(cached["id"])
            return self._cached_response(cached, not_modified=True)
        if 200 <= status < 300:
            sha = None
            fetched_at = None
            if self.store is not None:
                sha = self.store.save_fetch(
                    source,
                    url,
                    status,
                    resp_headers.get("etag"),
                    resp_headers.get("last-modified"),
                    body,
                    final_url=final_url if final_url != url else None,
                )
                fetched_at = self.store.now_iso()
            return Response(url, status, resp_headers, body, sha256=sha, fetched_at=fetched_at)
        raise HttpStatusError(status, url)

    def fetch(self, url, params=None, *, source="", ttl=None, min_interval=None, headers=None, force=False):
        full = self._build_url(url, params)
        parts = urllib.parse.urlsplit(full)
        if parts.scheme not in ("http", "https") or not parts.netloc:
            raise RedirectRefused("unsupported URL %s" % full)
        self._check_denied(full)
        if self.dry_run:
            cached = self.store.latest_fetch(full) if self.store is not None else None
            self.planned.append((full, "cache" if cached is not None else "network"))
            raise DryRunSkip(full)
        if ttl is None:
            ttl = self.cache_ttl
        return self._fetch_cached(full, source, ttl, True, headers, min_interval, force=force)
