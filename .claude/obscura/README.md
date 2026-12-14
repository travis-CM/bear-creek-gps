# obscura-setup

Sets up [Obscura](https://github.com/h4ckf0r0day/obscura), an open-source headless browser, in a Claude cloud session. It replaces Firecrawl for browsing, scraping and search.

## Use
```bash
git clone https://github.com/travis-CM/obscura-setup ~/obscura-setup   # or download setup.sh
bash ~/obscura-setup/setup.sh
~/.obscura/obscura fetch --dump markdown https://example.com   # read a page
bash ~/obscura-setup/search.sh "HVAC companies Keller TX"      # web search
```

## Notes
- Checksum-verified against the official release. To update, change `VERSION` and `SHA256` in `setup.sh`.
- Search: the built-in Keenable search works. DuckDuckGo's HTML page blocks it with a human check.
- Interactive browsing (click, fill, screenshots, tabs): `obscura mcp` exposes `browser_*` tools over stdio JSON-RPC.
- Logged-in sites (Instagram, Service Fusion) still go through Chrome.
