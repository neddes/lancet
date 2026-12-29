# Lancet landing page

Run `./build.sh` from this directory on a build host with Git, Blood 0.0.26 and Clang 16+. The script checks out the pinned [blood-web](https://github.com/anomalyco/blood-web/tree/49f7dca595840836a4edbdd2894113de9f5e3cd0) revision in the ignored framework directory. Wrangler runs the same command and serves dist. Run `blood check` and `blood test` after the first build.

The landing package generates static HTML and inlines style.css. The framework supplies blood-dom for the gallery. The Cloudflare Worker still serves the installer and redirects. Keep the original JPEG for the full-size view and social previews.

## Cold page loads

The baseline is web/public from bb07e45. To repeat on a test host with Playwright 1.60.0 and Chromium installed, run from the repository root after building the page.

```sh
baseline=$(mktemp -d)
git archive bb07e45 web/public | tar -x -C "$baseline"
node scripts/benchmark-landing.cjs "$baseline/web/public" web/dist
```

Medians of 11 fresh browser contexts per page and viewport, alternating order, Chromium 148 on Linux. Both sites used the same local server with gzip for text, 80 ms simulated latency and 10 Mbit/s download. Phone used 402 × 874 at 2× and desktop used 1440 × 940 at 1×. Both picked the 960 pixel WebP. Larger displays can request the 1960 pixel file.

| Metric | Old phone | New phone | Old desktop | New desktop |
| --- | ---: | ---: | ---: | ---: |
| First contentful paint | 156 ms | 168 ms | 232 ms | 260 ms |
| Editor image download complete | 450 ms | 258 ms | 456 ms | 254 ms |
| Largest contentful paint | 156 ms | 300 ms | 552 ms | 308 ms |
| Encoded response bodies | 343,462 B | 130,948 B | 343,462 B | 130,948 B |
| Requests | 3 | 6 | 3 | 6 |

The new hero puts the editor in the first phone viewport. The old phone page reached its largest paint before the editor downloaded. These figures compare the complete designs, including layout, image compression and the framework runtime. They do not measure Blood execution speed or production CDN performance. They were taken before the feature slide was added; its three pictures load only when you scroll near them.


## Video

The demo uses the v5 launch film. The public file is https://media.lancet.dev/lancet-demo.mp4 in the lancet-media R2 bucket. Keep the MP4 outside the static build. The poster is a WebP frame from 5.29 seconds. Chromium requested the poster during the cold load and made no MP4 request until playback. The browser controls playback and seeking.
