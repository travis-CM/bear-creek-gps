---
name: obscura
description: Main web search and browsing engine. Use Obscura FIRST for any web search, reading a page, or scraping, before WebSearch, WebFetch or Firecrawl.
---

# Obscura: the main search engine

Travis's standing rule: Obscura is the primary browser and search engine. It replaces Firecrawl, which runs out of credits.

## Setup (automatic)
The repo's SessionStart hook runs `.claude/obscura/setup.sh`, which installs to `~/.obscura/obscura` with a verified checksum. If the binary is missing, run `bash .claude/obscura/setup.sh`.

## Order of tools
1. **Search:** `bash .claude/obscura/search.sh "query"` (built-in Keenable search; free, no account).
2. **Read a page:** `bash .claude/obscura/fetch.sh <url> [markdown|text|links|html]`. It loads fast (no settle wait) and retries with Obscura's full wait (up to 5s) only when the page comes back under 1,500 characters. Raw CLI: `~/.obscura/obscura fetch --dump markdown --wait 0 <url>`.
3. **Many pages:** `~/.obscura/obscura scrape ...` (see `--help`).
4. **Interactive (click, fill, screenshot, tabs):** `~/.obscura/obscura mcp` exposes `browser_*` tools over stdio JSON-RPC.
5. **Fallbacks only** when Obscura fails or is blocked (Cloudflare checks, Amazon, G2): Firecrawl first, then WebSearch/WebFetch (Travis, 2026-12-25).
6. **Logged-in sites** (Instagram, Service Fusion, his accounts): use Claude in Chrome.

## Known limits
- DuckDuckGo and Google results pages show human checks. Use the built-in search, not search-page scraping, and never try to solve or bypass a check.
- No logins persist between sessions.
