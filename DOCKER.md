# Running animepahe-dl in Docker

The container wraps [`animepahe-dl.sh`](animepahe-dl.sh) so you don't have to install
`curl-impersonate`, `jq`, `fzf`, `yt-dlp[curl-cffi]`, Node and a headless Firefox build on
your machine. Arguments you pass on the command line go straight through to the script, and
everything it writes (episodes, `anime.list`, `config.json`) lands in a mounted volume.

## Table of Contents

- [What was added](#what-was-added)
- [Quick start](#quick-start)
- [Usage](#usage)
- [Where files are stored](#where-files-are-stored)
- [Refreshing config.json](#refreshing-configjson)
- [Configuration](#configuration)
- [How it works](#how-it-works)
- [Known limitation: Cloudflare](#known-limitation-cloudflare)
- [Troubleshooting](#troubleshooting)

## What was added

| File | Purpose |
| --- | --- |
| `Dockerfile` | Builds an image with every dependency of `animepahe-dl.sh` and `getcf.js` |
| `docker-compose.yml` | Two services: `animepahe-dl` (the downloader) and `getcf` (cf_clearance refresh) |
| `docker/entrypoint.sh` | Passes arguments to the script and keeps its working directory on the volume |
| `.dockerignore` | Keeps the build context (and your `config.json`) out of the image |

No existing file was modified apart from `.gitignore`, which now ignores the `downloads/`
directory. `animepahe-dl.sh` and `getcf.js` run unmodified inside the container.

## Quick start

```bash
docker compose build
docker compose run --rm animepahe-dl -a 'one punch man' -e 1
```

The first build takes a few minutes: it downloads `curl-impersonate`, installs `yt-dlp`, and
bakes in the Camoufox/Camoucat Firefox build (~1.3 GB download, so the image is large).

There is no `config.json` step to do by hand — on the first run, if `config.json` is missing,
the container launches the headless browser itself and writes one.

## Usage

Everything after the service name is forwarded verbatim to `animepahe-dl.sh`:

```bash
# help
docker compose run --rm animepahe-dl --help

# search by name, pick in fzf, download episode 1
docker compose run --rm animepahe-dl -a 'attack on titan' -e 1

# by slug, all episodes, 720p
docker compose run --rm animepahe-dl -s 308f5756-6715-e404-998d-92f16b9d9858 -e '*' -r 720

# episode range and list, with English audio
docker compose run --rm animepahe-dl -a jujutsu -e 2,5-7 -o eng

# print the m3u8 link only
docker compose run --rm animepahe-dl -s SLUG -e 5 -l
```

`docker compose run` allocates a TTY, which `fzf` and the "Which episode(s) to download:"
prompt both need. Prefer it over `docker compose up`.

If you do want `docker compose up`, pass arguments through the `ANIMEPAHE_ARGS` environment
variable instead, since `up` takes no argv:

```bash
ANIMEPAHE_ARGS="-s SLUG -e 1-3" docker compose up
```

Two extra first arguments are handled by the entrypoint rather than the script:

```bash
docker compose run --rm animepahe-dl getcf    # refresh config.json
docker compose run --rm animepahe-dl shell    # a bash prompt inside the container
```

## Where files are stored

The volume is mounted at `/data` in the container and defaults to `./downloads` on the host:

```
downloads/
├── config.json           # cf_clearance + user-agent, written by getcf.js
├── anime.list            # anime slug/uuid cache
├── .animepahe-dl.sh      # copy of the script, see "How it works"
└── One Punch Man 2/
    ├── .source.json      # episode metadata
    └── 1.mp4             # downloaded episode
```

Point it somewhere else with `ANIMEPAHE_DOWNLOAD_DIR`:

```bash
ANIMEPAHE_DOWNLOAD_DIR=/mnt/media/anime docker compose run --rm animepahe-dl -a 'bleach' -e 1
```

Because `config.json` lives on the volume, the Cloudflare clearance survives container
restarts and image rebuilds.

## Refreshing config.json

`cf_clearance` expires (typically within the hour). When the script reports
`No search result... Need a new cf value in config.json`, refresh it:

```bash
docker compose run --rm getcf
```

That runs `getcf.js` against the Firefox build baked into the image and rewrites
`downloads/config.json`. You can still write the file by hand — see
[Manual configuration](README.md#manual-configuration) — and set `ANIMEPAHE_AUTO_CF=0` to stop
the container from fetching one automatically.

## Configuration

| Variable | Default | Meaning |
| --- | --- | --- |
| `ANIMEPAHE_DOWNLOAD_DIR` | `./downloads` | Host path mounted at `/data` |
| `ANIMEPAHE_ARGS` | *(empty)* | Script arguments for `docker compose up` |
| `ANIMEPAHE_AUTO_CF` | `1` | Fetch a `config.json` automatically when it's missing |
| `ANIMEPAHE_DATA_DIR` | `/data` | Data directory inside the container |

Build arguments: `CURL_IMPERSONATE_VERSION` (default `2.5.0`) pins the
[curl-impersonate](https://github.com/lexiforest/curl-impersonate) release. `amd64` and
`arm64` are both supported.

Downloads are written by `root` by default. On Linux, uncomment `user:` in
`docker-compose.yml` to have them owned by your own account:

```yaml
    user: "1000:1000"
```

## How it works

`animepahe-dl.sh` resolves everything relative to its own location:

```bash
_SCRIPT_PATH=$(dirname "$(realpath "$0")")
```

It reads `$_SCRIPT_PATH/config.json`, writes `$_SCRIPT_PATH/anime.list`, and saves episodes to
`$_SCRIPT_PATH/<anime name>/<episode>.mp4`. A symlink won't move those writes, because
`realpath` resolves it back to the real file.

So the entrypoint copies the script into the data directory as `/data/.animepahe-dl.sh` and
executes it from there, which makes `/data` its script path and puts every file it produces on
the volume. The copy is refreshed whenever the image's version differs, so rebuilding picks up
script changes.

`getcf.js` has the same habit — it writes `__dirname + '/config.json'`. That one is handled with
a symlink (`/app/config.json` → `/data/config.json`), since Node's `writeFile` follows symlinks.

The image also strips carriage returns from the scripts at build time, so a repository cloned on
Windows with `core.autocrlf=true` still produces a working image.

## Known limitation: Cloudflare

Fetching a clearance works, but replaying it from `curl-impersonate` was rejected with HTTP 403
("Just a moment..." challenge) in testing on 2026-12-26 — with the default target and with the
`firefox160`, `firefox155` and `chrome154` profiles.

This looks like a property of the `cf_clearance` approach itself rather than of the container:
Cloudflare binds the cookie to the TLS/HTTP2 fingerprint of the browser that solved the
challenge, and `curl-impersonate` has no profile matching the Firefox 159 beta build that
Camoucat now ships. The container runs the upstream workflow unmodified, so if the clearance
stops being accepted, the fix belongs in the script's HTTP layer, not in the image.

## Troubleshooting

**`No search result... Need a new cf value in config.json`** — the clearance expired or was
rejected. Run `docker compose run --rm getcf`, and see the section above.

**`fzf` exits immediately / no anime list appears** — you are running without a TTY. Use
`docker compose run` rather than `docker compose up`, and drop `-T` if you added it.

**Permission errors writing to the volume** — the mounted directory isn't writable by the
container user. Either drop the `user:` override or `chown` the host directory to that UID.

**The build fails downloading Camoucat** — it pulls a ~1.3 GB browser build. Retry; the earlier
layers are cached.
