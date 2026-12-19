#!/usr/bin/env python3
"""Mirror the WordPress site dse.in.tum.de into a static tree.

Downloads the pages listed in the WordPress sitemap plus everything they
reference, rewrites same-domain URLs to root-relative paths, verifies that
internal links resolve inside the mirror, and atomically swaps
<state>/current to the fresh build. Exits non-zero, keeping the previous
build, if the sitemap, a page, or an internal link is broken; dead links
that are also dead upstream and missing assets are tolerated.
"""

import html
import logging
import os
import re
import shutil
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import deque

BASE = "https://dse.in.tum.de"
HOST = "dse.in.tum.de"
USER_AGENT = "dse-website-mirror/1.0 (+https://dse.in.tum.de/; static mirror of the chair website)"
# WordPress endpoints that must never end up in the public mirror.
SKIP_PREFIXES = ("/wp-admin", "/wp-login.php", "/xmlrpc.php", "/wp-cron.php", "/wp-json")
# Reference values that never point at a mirrored file.
SKIP_SCHEMES = ("data:", "mailto:", "javascript:", "#")
SITEMAP_URL = BASE + "/wp-sitemap.xml"
MAX_PAGE_URLS = 2000
REQUEST_TIMEOUT = 30
RETRIES = 3
DELAY = 0.2
KEEP_BUILDS = 3
CSS_MAX_DEPTH = 3
MAX_BODY = 200 * 1024 * 1024

log = logging.getLogger("dse-website-mirror")

ATTR_RE = re.compile(r"""(href|src|srcset)\s*=\s*(["'])(.*?)\2""", re.S)
CSS_URL_RE = re.compile(r"""url\(\s*(["']?)(.*?)\1\s*\)""", re.S)
CSS_IMPORT_RE = re.compile(r"""@import\s+(["'])([^"']*)\1""", re.S)
SITEMAP_LOC_RE = re.compile(r"<loc>\s*([^<\s]+)\s*</loc>")


def same_host(url):
    parts = urllib.parse.urlsplit(url)
    return parts.scheme in ("http", "https") and (parts.hostname or "").lower() == HOST


def is_skipped(path):
    return any(
        path == prefix or path.startswith(prefix.rstrip("/") + "/")
        for prefix in SKIP_PREFIXES
    )


def norm_url(url):
    """Normalize a URL for dedup: lowercase host, no fragment, no query."""
    parts = urllib.parse.urlsplit(url)
    path = urllib.parse.unquote(parts.path or "/")
    return f"{parts.scheme}://{(parts.hostname or '').lower()}{path}"


def path_to_rel(path):
    """Map a URL path to a filesystem path relative to the mirror root."""
    parts = [p for p in urllib.parse.unquote(path).split("/") if p not in ("", ".", "..")]
    return os.path.join(*parts) if parts else ""


def has_extension(path):
    return "." in path.rstrip("/").rsplit("/", 1)[-1]


def attr_urls(attr, value):
    """Yield the URLs referenced by one href/src/srcset attribute value."""
    if attr == "srcset":
        for entry in value.split(","):
            entry = entry.strip()
            if entry:
                yield entry.split(None, 1)[0]
    elif value:
        yield value


def rewrite_url(url):
    """Rewrite absolute same-domain URLs to root-relative paths."""
    for prefix in ("https://", "http://", "//"):
        if url.lower().startswith(prefix + HOST):
            rest = url[len(prefix) + len(HOST):]
            if rest and rest[0] not in "/?#":
                continue  # e.g. dse.in.tum.de.evil.example
            return "/" + rest.lstrip("/")
    return url


def rewrite_srcset(value):
    out = []
    for entry in value.split(","):
        pieces = entry.strip().split(None, 1)
        if pieces:
            pieces[0] = rewrite_url(pieces[0])
            out.append(" ".join(pieces))
    return ", ".join(out)


def doc_base(relpath):
    """Base URL of the document at the given mirror-relative path."""
    dirpart = os.path.dirname(relpath).replace(os.sep, "/")
    return f"{BASE}/{dirpart}/" if dirpart else BASE + "/"


def safe_url(url):
    """Percent-encode non-ASCII characters and drop the fragment."""
    parts = urllib.parse.urlsplit(url)
    path = urllib.parse.quote(urllib.parse.unquote(parts.path), safe="/%~:@!$&'()*+,;=")
    query = urllib.parse.quote(parts.query, safe="=&%~:@!$'()*+,;/")
    # Fragments are never sent to the server; dropping them also avoids
    # 400s from request targets containing '#'.
    return urllib.parse.urlunsplit((parts.scheme, parts.netloc, path, query, ""))


def fetch(url):
    """Return (status, content_type, body, final_url); raises on network failure."""
    url = safe_url(url)
    last = None
    for attempt in range(1, RETRIES + 1):
        req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "*/*"})
        try:
            with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT) as resp:
                body = resp.read(MAX_BODY + 1)
                if len(body) > MAX_BODY:
                    raise ValueError(f"body too large: {url}")
                return resp.status, resp.headers.get("Content-Type", ""), body, resp.geturl()
        except urllib.error.HTTPError as err:
            if err.code in (429, 500, 502, 503, 504) and attempt < RETRIES:
                last = err
                time.sleep(2 * attempt)
                continue
            body = err.read(MAX_BODY) if err.fp else b""
            ctype = err.headers.get("Content-Type", "") if err.headers else ""
            return err.code, ctype, body, url
        except (urllib.error.URLError, TimeoutError, OSError) as err:
            last = err
            if attempt < RETRIES:
                time.sleep(2 * attempt)
    raise RuntimeError(f"fetch failed after {RETRIES} attempts: {url}: {last}")


class Mirror:
    def __init__(self, build_dir):
        self.build_dir = build_dir
        self.seen = set()      # normalized URLs already queued
        self.dead = set()      # URLs that are 404 on the live site too
        self.redirects = {}    # normalized URL -> redirect target path
        self.pages = set()     # mirrored page paths
        self.assets = set()    # mirrored asset paths
        self.failed_assets = 0
        self.fetched_assets = 0
        self.fatal = []
        self.page_queue = deque()
        self.asset_queue = deque()
        self.css_depth = {}

    # -- enqueueing ---------------------------------------------------------
    def _enqueue(self, url, page=False, depth=0):
        if not same_host(url):
            return
        parts = urllib.parse.urlsplit(url)
        if is_skipped(parts.path) or (page and parts.query):
            return
        key = norm_url(url)
        if key in self.seen:
            return
        if page and len(self.page_queue) + len(self.pages) >= MAX_PAGE_URLS:
            log.warning("page cap reached, skipping %s", url)
            return
        self.seen.add(key)
        if page:
            self.page_queue.append(url)
        else:
            self.css_depth[key] = depth
            self.asset_queue.append(url)

    def _discover(self, url, depth=0):
        """Queue a referenced URL as a page or an asset, depending on its shape."""
        page = not has_extension(urllib.parse.urlsplit(url).path)
        self._enqueue(url, page=page, depth=depth)

    # -- processing ---------------------------------------------------------
    def save(self, relpath, data, mode=0o644):
        dest = os.path.join(self.build_dir, relpath)
        os.makedirs(os.path.dirname(dest) or self.build_dir, exist_ok=True)
        with open(dest, "wb") as fh:
            fh.write(data)
        os.chmod(dest, mode)

    def process_page(self, url):
        status, _ctype, body, final = fetch(url)
        if status == 404:
            log.warning("dead upstream page (404): %s", url)
            self.dead.add(norm_url(url))
            return
        if status != 200:
            self.fatal.append(f"page {url}: HTTP {status}")
            return
        self._record_redirect(url, final)
        text = body.decode("utf-8", errors="surrogateescape")
        for attr, _quote, value in ATTR_RE.findall(text):
            for ref in attr_urls(attr, html.unescape(value)):
                self._discover(urllib.parse.urljoin(final, ref))
        rewritten = ATTR_RE.sub(self._rewrite_attr, text)
        path = urllib.parse.urlsplit(final).path
        rel = path_to_rel(path)
        if not rel:
            rel = "index.html"
        elif not has_extension(path):
            rel = os.path.join(rel, "index.html")
        self.save(rel, rewritten.encode("utf-8", errors="surrogateescape"))
        self.pages.add(path)

    def _rewrite_attr(self, match):
        attr, quote, value = match.groups()
        value = html.unescape(value)
        if attr == "srcset":
            value = rewrite_srcset(value)
        else:
            value = rewrite_url(value)
        return f"{attr}={quote}{value.replace('&', '&amp;')}{quote}"

    def _record_redirect(self, url, final):
        if same_host(final):
            req_key, fin_key = norm_url(url), norm_url(final)
            if req_key != fin_key:
                self.redirects[req_key] = urllib.parse.urlsplit(final).path

    def process_asset(self, url):
        status, ctype, body, final = fetch(url)
        rel = path_to_rel(urllib.parse.urlsplit(final).path)
        if not rel:
            return
        if status == 404:
            log.warning("dead upstream asset (404): %s", url)
            self.dead.add(norm_url(url))
            return
        if status != 200:
            self.failed_assets += 1
            log.warning("asset failed HTTP %s: %s", status, url)
            return
        self._record_redirect(url, final)
        self.save(rel, body)
        self.assets.add(rel)
        self.fetched_assets += 1
        if "css" in ctype.lower():
            depth = self.css_depth.get(norm_url(url), 0)
            if depth < CSS_MAX_DEPTH:
                self._scan_css(body.decode("utf-8", errors="surrogateescape"), final, depth)

    def _scan_css(self, text, css_url, depth):
        # CSS_URL_RE covers url() inside @import too; CSS_IMPORT_RE only
        # adds the quoted-string form.
        refs = [m.group(2) for m in CSS_URL_RE.finditer(text)]
        refs += [m.group(2) for m in CSS_IMPORT_RE.finditer(text)]
        for ref in refs:
            self._discover(urllib.parse.urljoin(css_url, ref), depth + 1)

    def run(self):
        self._enqueue(BASE + "/robots.txt")
        self._enqueue(SITEMAP_URL)
        while self.asset_queue or self.page_queue:
            while self.asset_queue:
                url = self.asset_queue.popleft()
                try:
                    if Mirror.is_sitemap(url):
                        self._fetch_sitemap(url)
                    else:
                        self.process_asset(url)
                except Exception as err:  # keep mirroring the remaining URLs
                    self.failed_assets += 1
                    log.warning("asset error %s: %s", url, err)
                time.sleep(DELAY)
            while self.page_queue:
                url = self.page_queue.popleft()
                try:
                    self.process_page(url)
                except Exception as err:
                    self.fatal.append(f"page {url}: {err}")
                time.sleep(DELAY)
        return self.finish()

    @staticmethod
    def is_sitemap(url):
        path = urllib.parse.urlsplit(url).path
        return path.endswith(".xml") and "sitemap" in path

    def _fetch_sitemap(self, url):
        try:
            status, _ctype, body, final = fetch(url)
        except Exception as err:
            self.fatal.append(f"sitemap {url}: {err}")
            return
        if status != 200:
            self.fatal.append(f"sitemap {url}: HTTP {status}")
            return
        rel = path_to_rel(urllib.parse.urlsplit(final).path)
        if rel:
            self.save(rel, body)
        for loc in SITEMAP_LOC_RE.findall(body.decode("utf-8", errors="replace")):
            # Never mirror the author archives WordPress lists separately.
            if Mirror.is_sitemap(loc) and "users" in loc:
                continue
            self._discover(loc)

    # -- verification and swap ----------------------------------------------
    def apply_redirects(self):
        """Rewrite references to URLs the live site redirects elsewhere."""
        if not self.redirects:
            return
        changed = 0
        for root, _dirs, files in os.walk(self.build_dir):
            for name in files:
                if not name.endswith((".html", ".css")):
                    continue
                full = os.path.join(root, name)
                rel = os.path.relpath(full, self.build_dir).replace(os.sep, "/")
                base = doc_base(rel)
                with open(full, encoding="utf-8", errors="surrogateescape") as fh:
                    text = fh.read()
                if name.endswith(".html"):
                    new = ATTR_RE.sub(lambda m: self._redirect_attr(m, base), text)
                else:
                    new = CSS_URL_RE.sub(lambda m: self._redirect_css(m, base), text)
                    new = CSS_IMPORT_RE.sub(lambda m: self._redirect_import(m, base), new)
                if new != text:
                    changed += 1
                    with open(full, "w", encoding="utf-8", errors="surrogateescape") as fh:
                        fh.write(new)
        if changed:
            log.info("applied %d redirects in %d files", len(self.redirects), changed)

    def _resolve_redirect(self, value, base):
        """Return the mirrored path a URL reference redirects to, else None."""
        if not value or value.startswith(SKIP_SCHEMES):
            return None
        url = urllib.parse.urljoin(base, value)
        if not same_host(url):
            return None
        return self.redirects.get(norm_url(url))

    def _redirect_attr(self, match, base):
        attr, quote, value = match.groups()
        target = self._resolve_redirect(html.unescape(value), base)
        if target is None:
            return match.group(0)
        return f"{attr}={quote}{target}{quote}"

    def _redirect_css(self, match, base):
        target = self._resolve_redirect(match.group(2), base)
        if target is None:
            return match.group(0)
        return f"url({match.group(1)}{target}{match.group(1)})"

    def _redirect_import(self, match, base):
        target = self._resolve_redirect(match.group(2), base)
        if target is None:
            return match.group(0)
        return f"@import {match.group(1)}{target}{match.group(1)}"

    def verify(self):
        missing = []

        def check(target, source, base):
            if not target or target.startswith(SKIP_SCHEMES):
                return
            if target.startswith("//"):
                target = "https:" + target
            url = urllib.parse.urljoin(base, target)
            if not same_host(url):
                return
            key = norm_url(url)
            if key in self.redirects:
                url = BASE + self.redirects[key]
                key = norm_url(url)
            path = urllib.parse.urlsplit(url).path
            if is_skipped(path) or key in self.dead:
                return
            rel = path_to_rel(path)
            if not rel or has_extension(path):
                candidates = [rel]
            else:
                candidates = [os.path.join(rel, "index.html"), rel]
            if not any(os.path.exists(os.path.join(self.build_dir, c)) for c in candidates):
                missing.append((source, target))

        for root, _dirs, files in os.walk(self.build_dir):
            for name in files:
                if not name.endswith((".html", ".css")):
                    continue
                full = os.path.join(root, name)
                rel = os.path.relpath(full, self.build_dir).replace(os.sep, "/")
                base = doc_base(rel)
                with open(full, encoding="utf-8", errors="replace") as fh:
                    text = fh.read()
                if name.endswith(".html"):
                    for attr, _quote, value in ATTR_RE.findall(text):
                        for ref in attr_urls(attr, html.unescape(value)):
                            check(ref, rel, base)
                else:
                    for match in CSS_URL_RE.finditer(text):
                        check(html.unescape(match.group(2)), rel, base)
        return missing

    def finish(self):
        if self.fatal:
            for err in self.fatal:
                log.error("%s", err)
            return False
        self.apply_redirects()
        missing = self.verify()
        if missing:
            log.error("%d broken internal links, e.g.:", len(missing))
            for source, target in missing[:30]:
                log.error("  %s -> %s", source, target)
            return False
        total = self.fetched_assets + self.failed_assets
        if total and self.failed_assets / total > 0.1:
            log.error("too many failed assets: %d/%d", self.failed_assets, total)
            return False
        log.info(
            "mirrored %d pages, %d assets (%d bytes), %d dead upstream",
            len(self.pages), self.fetched_assets,
            sum(os.path.getsize(os.path.join(self.build_dir, r)) for r in self.assets),
            len(self.dead),
        )
        return True


def prune(builds_dir):
    for old in sorted(os.listdir(builds_dir))[:-KEEP_BUILDS]:
        shutil.rmtree(os.path.join(builds_dir, old), ignore_errors=True)


def main():
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} STATE_DIR", file=sys.stderr)
        return 2
    state_dir = os.path.abspath(sys.argv[1])
    builds_dir = os.path.join(state_dir, "builds")
    os.makedirs(builds_dir, exist_ok=True)
    name = time.strftime("%Y%m%dT%H%M%SZ-", time.gmtime()) + str(os.getpid())
    build_dir = os.path.join(builds_dir, name)
    os.makedirs(build_dir)
    started = time.time()
    mirror = Mirror(build_dir)
    if not mirror.run():
        shutil.rmtree(build_dir, ignore_errors=True)
        log.error("mirror build failed, keeping previous build")
        return 1
    tmp = os.path.join(state_dir, "current.tmp")
    if os.path.lexists(tmp):
        os.unlink(tmp)
    os.symlink(build_dir, tmp)
    os.replace(tmp, os.path.join(state_dir, "current"))
    prune(builds_dir)
    log.info("published %s in %.1fs", name, time.time() - started)
    return 0


if __name__ == "__main__":
    sys.exit(main())
