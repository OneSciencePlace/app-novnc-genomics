# How app-novnc-genomics works

The design of the image, for people changing it or building a desktop app from
it. The shared session files it uses (the gate, the session directory, the
supervisor) are described in
[app-kit's `web/README.md`](https://github.com/OneSciencePlace/app-kit/blob/main/web/README.md),
which is also in the image at `/app/web/README.md`.

## The shape

The nginx gate listens on the session's one TCP port; behind it, everything is
a Unix socket in the session directory, `$OSP_APP_SOCK_DIR`:

```
browser ──▶ $OSP_APP_BIND:$OSP_APP_PORT     the gate (nginx)
                       │
                       ▼
            $OSP_APP_SOCK_DIR/app.sock      the router (nginx), by path:
                       │
                       ├─ /           ▶ novnc.sock     websockify, and noVNC's web pages
                       │                    │
                       │                    ▼
                       │                vnc.sock       Xvnc (the X server), with the desktop on it
                       ├─ /jupyter/   ▶ jupyter.sock   JupyterLab   (OSP_JUPYTER=1)
                       └─ /rstudio/   ▶ rstudio.sock   RStudio Server (OSP_RSTUDIO=1)

            $OSP_APP_SOCK_DIR/dbus.sock     the desktop's session bus
```

Every interactive OSP app has this shape: the app on a Unix socket, the gate
in front. The gate forwards to one socket, `app.sock`; here a second nginx,
the router, listens there and sends each request on by its path, so the
desktop, JupyterLab and RStudio share the session's one link and its sign-in.

## The session's processes

The session is several processes, so `entrypoint.sh` does not `exec` any of them.
It stays and watches them through the kit's `web/supervise.sh`:

| Process | Role | If it exits |
|---|---|---|
| Xvnc | the X server and VNC server, on `vnc.sock` | the session ends (`1`) |
| fluxbox | the window manager; the session *leader* | logging out ends the session with `0`; dying, with `1` |
| websockify | serves noVNC and bridges its websocket to `vnc.sock` | the session ends (`1`) |
| nginx (router) | sends requests from `app.sock` to noVNC, JupyterLab or RStudio, by path | the session ends (`1`) |
| nginx | the gate | the session ends (`1`) |
| jupyter-lab | JupyterLab, on `jupyter.sock`; a *helper*, started only when `OSP_JUPYTER=1` | nothing: **File > Shut Down** ends JupyterLab only |
| osp-rstudio | runs RStudio Server (`rserver`, on `rstudio.sock`) and stops it together with the R sessions (`rsession`) it starts; a *helper*, started only when `OSP_RSTUDIO=1` | nothing: the desktop and JupyterLab carry on |
| dbus-daemon | the session bus, on `dbus.sock`; a *helper* | nothing: the desktop carries on without it |
| pcmanfm | the desktop: background, icons, file windows; a *helper* | nothing: fluxbox's menu (a click on the background) takes over |
| xfce4-terminal | a terminal in the working directory; a *helper* | nothing: closing it is allowed |
| IGV (`java`) | the genome viewer, on `IGV_GENOME`; a *helper*, started only when `IGV_GENOME` is set | nothing: its icon starts it again |

Firefox, the text editor, file windows, and IGV without `IGV_GENOME` are not
started with the session; the desktop's icons start them, and they inherit
PCManFM's environment, which has no token.

Each runs in its own process group, so stopping it stops whatever it started.
On SIGTERM the session ends `143` (SIGINT, `130`). Cleanup stops everything in
reverse order of starting, Xvnc last, then removes the session directory.
Output from each process reaches the job's stderr with a `[name] ` prefix;
fluxbox's own messages go to `fluxbox.log` in the session directory (about 150
lines on every start, as it fills in a fresh home's defaults).


## Design notes

**Unix sockets behind the gate.** Xvnc listens for VNC on
`$OSP_APP_SOCK_DIR/vnc.sock` (`-rfbunixpath`, and `-rfbport -1` for no TCP
port); websockify on `$OSP_APP_SOCK_DIR/novnc.sock` (`--unix-listen`), and
the router on `app.sock`. Xvnc
also runs `-nolisten tcp -nolisten local`, so X programs use the file socket
`/tmp/.X11-unix/X<n>` and the cookie in `$OSP_APP_SOCK_DIR/Xauthority`.

**The session directory.** `$OSP_APP_SOCK_DIR` is made by the kit's
`session-env.sh` with `mktemp -d` under `/tmp`. The gate's rendered
`nginx.conf`, the X cookie, the sockets and `XDG_RUNTIME_DIR` are all there;
large files go under `$TMPDIR` instead.

**websockify's temporary files** also go in the session directory (`TMPDIR`
for websockify only). It is written in Python, and since Python 3.14 its
multiprocessing starts a "forkserver" that listens on a Unix socket in the
temporary directory.

**No VNC password.** Xvnc runs `-SecurityTypes None`; the browser reaches it
through the gate.

**Readiness.** The gate's `/healthz` needs no token and answers `ok` (200)
once websockify answers through the router, 503 before; nothing from the desktop
comes back through it. `OSP_APP_HEALTH_PATH=vnc.html` is what the gate asks
websockify for.

**Display numbers.** Under the run profile `/tmp` is private and display `:1`
is always free. Without it, the X lock (`/tmp/.X<n>-lock`) and socket
(`/tmp/.X11-unix/X<n>`) are shared with every user of the machine, so the
entrypoint tries `:1`, `:2`, … up to `:64` until one works. Set `VNC_DISPLAY`
only to demand a particular number.

**The page that connects by itself.** noVNC's client is `vnc.html`, which
needs URL parameters to connect on its own, but the gate drops the URL's query
after it swaps the token for a cookie. So the image has an `index.html` that
redirects to `vnc.html?autoconnect=true&resize=remote&reconnect=true`.

**`/tmp/.X11-unix`.** X makes this folder only when it runs as root, which it
never does here. The `Dockerfile` makes it for Docker; the entrypoint makes it
for Apptainer, with mode `1777` so that on a shared `/tmp` it never locks other
users out. If it exists and is not writable, the entrypoint stops and says so,
rather than trying every display number and ending with a misleading "no free
X display".

**`HOME` and `XDG_CACHE_HOME`.** The image sets them to `/tmp` and
`/tmp/.cache`. Where those are still in effect, the kit's `session-env.sh`
moves them into the session (`HOME` into the session directory, the cache
under `$TMPDIR`), because on a shared `/tmp` they would belong to whichever
user ran first. A value the job sets itself is kept.

**Websockets.** The gate uses HTTP/1.1 with the `Upgrade` and `Connection`
headers and a 24-hour read timeout. Without these, the noVNC page loads and
stays black.

**Scratch.** Large temporary files go to `$TMPDIR`, which the run profile
points at the job directory. A scheduler's `/scratch/$USER/job.N` may not be
bound into the container, so the entrypoint tries `$TMPDIR`, `/tmp` and
`$HOME` in turn and says on stderr which it used.

## The genomics desktop

**The desktop.** It is the desktop of
[app-object-detection-novnc-pcmanfm](https://github.com/OneSciencePlace/app-object-detection-novnc-pcmanfm):
fluxbox as the window manager and session leader, PCManFM for the background,
the icons and the file windows, xfce4-terminal (started `--disable-server`),
mousepad, Papirus icons, and a session bus. What differs here:

- **Nothing is copied into the home but the icons.** The launchers are in
  `/usr/share/applications` (`config/desktop/applications/`), and the
  settings are system defaults in the XDG places: `/etc/xdg/libfm/libfm.conf`
  (`quick_exec=1`: a launcher starts on a double click, without asking),
  `/etc/xdg/pcmanfm/default/pcmanfm.conf` (the desktop's colors, the file
  windows' layout), `/etc/xdg/gtk-3.0/settings.ini` (theme, icons, no
  animations) and `/usr/share/applications/mimeapps.list` (text files open in
  the editor, folders in a file window). A user who changes a setting gets
  their own copy under `~/.config`, which wins; otherwise a persistent home
  takes a fix from a newer image.
- **The icons are links.** At start, unless `OSP_SEED_DESKTOP=0`,
  `entrypoint.sh` puts in `~/Desktop` a link to each launcher that is missing
  there: Files, Terminal, Text Editor, IGV, Firefox (only when the home is
  persistent) and Log out. Links, not copies, so a persistent home's icons
  follow the image; a deleted one comes back next session, and a file of the
  user's with the same name is kept. Each link gets a date of its own, since
  PCManFM orders the icons by date.
- **No thumbnailer.** The lab's files are text, so tumbler is not installed
  and thumbnails are off. No image viewer either.
- **No file window at the start,** only the terminal, placed right of the
  icons so they stay in view.
- **Images load without glycin's sandbox.** GTK draws every image, icons
  included, through glycin, which runs its loaders inside a bubblewrap
  sandbox when a quick test says one works. Under Apptainer the test passes
  but the sandbox itself fails, so nothing loads: the icons are blank and
  PCManFM aborts on the first missing one, leaving fluxbox's background and
  menu. `/usr/bin/bwrap` is therefore a stand-in (`config/desktop/bwrap`)
  that fails the test the way bwrap does where it cannot make a user
  namespace, and glycin runs its loaders unsandboxed, as it already did under
  Docker. (Removing bwrap is not enough: glycin then still picks the sandbox
  and every load fails.)

PCManFM writes `~/.config/pcmanfm/default/desktop-items-0.conf` on its first
start, with the desktop's colors copied in; in a persistent home a later
change of those colors in the image does not reach it until that file is
deleted. fluxbox's own menu (`/etc/X11/fluxbox/fluxbox-menu`, with the same
entries) is the fallback if PCManFM's desktop is not running: then a click on
the background, left or right, opens it.

**Logging out.** The Log out icon, the fallback menu's Log out and
`end-session` (`config/desktop/end-session`, the template's) ask the
supervisor to end the session, after a confirmation (zenity) when there is a
display (`end-session --force` does not ask): SIGUSR1 to the pid in
`$OSP_APP_SOCK_DIR/supervisor.pid`, a second after `end-session` exits, as the
page's **End session** does. The session ends with status `0`. The box with
End session and the time left is also on the JupyterLab and RStudio pages
(`/jupyter/`, `/rstudio/`).

**The session bus** runs on `dbus.sock` in the session directory. `DBUS_SESSION_BUS_ADDRESS` is exported even when the bus did not
start, so no program starts one of its own. Programs the bus starts on demand
(xfconfd for the terminal's settings, dconf for the editor's) run in the
session too, with the same environment, and listen on nothing but the bus.
`NO_AT_BRIDGE=1` and `GTK_A11Y=none` keep GTK programs from starting an
accessibility bus.

**The tools.** Installed at build time, nothing downloaded at run time: NCBI
BLAST+, bedtools and samtools from Ubuntu, and Snakemake and Biopython in a
venv at `/opt/venv` (on `PATH`, and the source of the bare `python` that
Snakemake rules often call). The venv is built in a separate stage with a
compiler, because one of Snakemake's dependencies has no ready-built wheel for
Python 3.14; the compiler stays in that stage. Snakemake needs a user name
(`getpass.getuser()`); under Docker with a `--user` whose group is not `0`
there is no passwd entry, so `entrypoint.sh` sets `USER` and `LOGNAME` when
they are missing.

**No course in the image.** The image is the same for a one-off session and
for every course that uses these tools: a course's labs, data and instructions
are not in it. A course keeps them in a folder on the system, and its app
definition binds that folder read-only at `OSP_COURSE_DIR` (`/course`, a mount
point the image provides). Course material changes every term and tools do
not; keeping them apart means a fix to a lab needs no new image, no new digest
and no new release, and one image serves many courses.

**Seeding the course.** At start, unless `OSP_SEED_COURSE=0`, `entrypoint.sh`
copies what is under `OSP_COURSE_DIR` into the working directory:

- folders are made as real folders, because programs write their outputs
  into them;
- files up to `OSP_SEED_LINK_MB` (default 10 MB) are copied, to be read and
  changed; larger files (genomes, annotations) are symbolic links to the
  read-only original, so a session does not copy hundreds of MB;
- anything that exists is left alone, so with a persistent home a student's
  edits and results last, and a deleted file comes back at the next start;
- names starting with a dot are skipped.

It logs one line, `[course] from /course into <dir>: n copied, n linked, n
failed`. With nothing mounted, it does nothing. A working directory that is
not writable gets a warning, not a failed session.

**IGV.** IGV 2.19 (Broad's platform-independent build, checked against its
sha256) runs on Ubuntu's OpenJDK 21, through `/usr/local/bin/igv`, which
`exec`s Java (the kernel reports it as `java`). It passes `-o
/etc/xdg/igv/prefs.properties`, a preference override applied on top of the
user's own `~/igv/prefs.properties` at every start:

- `PORT_ENABLED=false`. IGV listens for batch commands on TCP 60151 by
  default; this turns it off. A user who turns the port on in IGV's
  preferences gets it back at the next start.
- `AUTO_UPDATE_GENOMES=FALSE`, because compute nodes are often offline.

IGV opens `IGV_GENOME`, which a course sets to a genome in its material: a
`.genome.json` (IGV's genome definition, which can add chromosome aliases when
a FASTA and its annotations name chromosomes differently), a FASTA with its
`.fai`, or an IGV genome ID (downloaded, so only with internet access). When
`IGV_GENOME` is not set, IGV does not start with the session, because its own
default genome (hg19) is a download; its icon is on the desktop. Its heap ceiling is
`IGV_MEMORY` (default `2g`): with a whole 89 MB GFF3 loaded, IGV uses about
1.1 GB.

**Firefox.** Firefox ESR comes from Mozilla's APT repository, because Ubuntu's
`firefox` package installs the snap, which cannot run in a container. Its
version is pinned, and the repository key is checked against Mozilla's
fingerprint at build. `/etc/firefox/policies/policies.json` does the following:

- sets the start page to NCBI BLAST;
- turns off updates, telemetry, studies and the terms-of-use dialog;
- turns off the downloads Firefox otherwise makes on first use (the OpenH264
  and DRM plugins);
- asks where to save each download.

Firefox serves nothing on a TCP port. NCBI's site needs the internet, which
many compute nodes lack; the other route is through noVNC's clipboard panel
or a portal download, to the user's own browser.

It needs name resolution too, and under the run profile a container has
none: `--no-mount bind-paths` leaves the image's empty `/etc/resolv.conf`
(and `/etc/hosts`), although `apptainer.conf` has `config resolv_conf = yes`.
Firefox then shows "Server Not Found" even on a node that reaches NCBI. The
fix is a system's, not the image's: a read-only bind of the host's
`/etc/resolv.conf` added to that system's run profile, for every app that
needs outbound access.

**Firefox only with a persistent home.** Its icon is on the desktop only
when the home is persistent. It starts Firefox through
`/usr/local/bin/ncbi-blast-web` (`config/firefox/ncbi-blast-web`), which
starts it only when the home is persistent and otherwise shows a message
pointing to the other route (the fallback menu and a terminal reach it in
every session). Firefox keeps its profile, about 50 MB, in the
home. Under the run profile without `--home`, the home is a small in-memory
folder (about 64 MB) shared with the session's sockets, so a profile there
could fill it and break the session. The profile cannot go in `$TMPDIR`
instead, because it holds cookies and the job directory takes no secrets.
"Persistent" is tested, not configured: a writable home that is not under `/tmp` or the
session directory and not on a tmpfs, which is what `--home <folder>` (or a
Docker volume at the home) gives. The start-up log says which case the
session is in (`[desktop] the home ... is persistent` or `... is not
persistent`). Before starting Firefox, the launcher removes a profile lock
left by an earlier session. On a local disk Firefox recovers by itself (its
fcntl lock dies with the process); on a home where fcntl locks do not work,
as on some NFS servers, Firefox falls back to a lock naming the host, and
after a job that ended while it ran on another node it would refuse to start
("already running"). Two sessions open at once on the same home share one
profile; that is not supported.

Inside Docker, Firefox cannot create the user namespace its sandbox prefers
(`CanCreateUserNamespace() ... EPERM` in the log) and runs with the remaining
layers. Its profile is about 50 MB in the home folder, most of it Firefox's
own security data (remote settings and certificate revocation lists).

## JupyterLab and RStudio

**The router.** `config/router/router.conf.template`, rendered at start into
`$OSP_APP_SOCK_DIR/router/nginx.conf` (only `OSP_APP_SOCK_DIR` and
`ROUTER_DIR` are replaced). It always has the three routes; when JupyterLab or
RStudio is off (no `jupyter.on` or `rstudio.on` in the session directory,
files `entrypoint.sh` makes when it starts them), or not yet listening, its
path answers 503 with a line saying so. It passes on the gate's forwarded
headers (`X-Forwarded-Proto: https` among them) and the websocket headers,
unbuffered, with the gate's 24-hour timeouts. Two adjustments:

- **Host.** The gate passes the host without its port. Behind the Satellite
  proxy (https on port 443) that is the whole address; on
  `http://localhost:6080` JupyterLab would see a websocket's `Origin`
  (`localhost:6080`) differ from `Host` (`localhost`) and refuse it. When
  the `Origin` names the same host, the router puts its port back into
  `Host`.
- **RStudio's redirects** name a scheme and host (`https://<host>/rstudio/…`,
  from the forwarded headers, without a port); the router makes them
  relative (`proxy_redirect`), so they work on any address.

**JupyterLab** runs as in
[app-jupyter](https://github.com/OneSciencePlace/app-jupyter)
(`docs/how-it-works.md` there): on a Unix socket, its own token off,
`allow_remote_access`, `trust_xheaders`, kernels on ipc sockets, Jupyter's
directories (`JUPYTER_CONFIG_DIR`, `JUPYTER_DATA_DIR`, `JUPYTER_RUNTIME_DIR`,
`IPYTHONDIR`) in the session directory; plus `base_url=/jupyter/` and
`root_dir` the working directory. Jupyter's directories are exported before
the desktop starts, so the desktop's terminal sees them too. It is the
`jupyter-lab` of `/opt/venv`, so its "Python 3" kernel has the image's Python
packages; the "R" kernel is IRkernel, installed in
`/usr/local/share/jupyter/kernels/ir`.

**`osp-venv`** (`config/jupyter/osp-venv`) is app-jupyter's command with one
difference. There `python3` is the system's Python and
`--system-site-packages` shows the image's packages; here the image's
packages are in the venv `/opt/venv`, which `--system-site-packages` would
not show. So the new environment is made from `/usr/bin/python3` (the
interpreter `/opt/venv` was made from) and gets a file
`osp-image-packages.pth` naming `/opt/venv`'s `site-packages`: the image's
packages come after the environment's own, so a package installed there
takes their place. It registers a kernel only when JupyterLab is on.
`PYTHONNOUSERSITE=1` is set for the whole session, as in app-jupyter.

**RStudio Server** is Posit's `.deb` for this Ubuntu, checked against its
sha256; its service files are removed. `entrypoint.sh` runs `rserver` as the
session's user with:

- `--server-user=$USER --auth-none=1`: no sign-in page; the session is the
  user's. rserver looks the user up by name, so the uid needs a passwd entry:
  Apptainer always makes one; under Docker, `--user <uid>:0` lets the kit add
  it (without one, the log says RStudio was not started);
- `--auth-minimum-user-id=0`: RStudio otherwise refuses uids below 1000;
- `--www-socket` on `rstudio.sock` and `--www-root-path=/rstudio`, the path
  the router strips;
- `--server-daemonize=0`, so the supervisor watches it;
- its data directory, pid file, SQLite database configuration and cookie key
  (new each session) in `$OSP_APP_SOCK_DIR/rstudio`;
- `--rsession-config-file`, a file there that starts R in the working
  directory;
- `--rsession-path=/usr/local/bin/osp-rsession` (`config/r/osp-rsession`).
  rserver starts each R session with an environment of its own making; this
  adds the session's `TMPDIR`, `XDG_CACHE_HOME`, `PYTHONNOUSERSITE`, `LANG`
  (the image's `C.UTF-8`) and `R_LIBS_USER` (from `rsession-env`, beside `rsession.conf`) and then
  becomes `rsession`.

rserver runs under `/usr/local/bin/osp-rstudio` (`config/r/osp-rstudio`),
which stays in the foreground for the supervisor. Each R session runs in a
process group of its own, so stopping rserver's group alone would leave them
running; on TERM, or when rserver exits, `osp-rstudio` sends TERM to rserver
and every R session, and KILL two seconds later to what is left
(`OSP_RSTUDIO_STOP_SECONDS`).

`rsession`, the R session, keeps RStudio's per-user state where RStudio
always does, `~/.local/share/rstudio` and `~/.config/rstudio`: with a
persistent home, open files and settings last between sessions.

**R** is Ubuntu's (`r-base-core`, pinned). The packages in `r-packages.txt`
are built in a stage of their own (`rlib`, with `r-base-dev` and the
development libraries) and only `/usr/local/lib/R/site-library` is copied
into the image, which has the runtime libraries they link to; the build warns
if one is missing. CRAN packages come from Posit Package Manager's snapshot
of `R_CRAN_DATE` and Bioconductor's from release `R_BIOC_VERSION` (the release
that goes with this R), both build arguments. `/etc/R/Rprofile.site` points
`install.packages()` at Package Manager's ready-built packages for this
Ubuntu. When JupyterLab or RStudio is on, `entrypoint.sh` chooses the user's R
library (`R_LIBS_USER`) and makes it if it is missing, so packages go there
without a question: with a persistent home, R's default under the home
(`~/R/x86_64-pc-linux-gnu-library/4.5`); otherwise, since that home is small
and lasts one session, `$TMPDIR/osp-R-library` (R's default again when
`TMPDIR` is the container's own `/tmp`). The log says which
(`[r] R packages a user installs go in ...`).

## Variables

| Variable | Default | Meaning |
|---|---|---|
| `OSP_APP_PORT` | `6080` | the one TCP port: the gate's |
| `OSP_APP_BIND` | `127.0.0.1` | the address the gate listens on; `0.0.0.0` only for a local `docker run -p`, or inside a Docker job's own network |
| `OSP_APP_TOKEN` | made up, and printed | the session's token, from the environment |
| `OSP_APP_TOKEN_NAME` | `token` | the URL parameter the token arrives in (`A-Z a-z 0-9 _`) |
| `OSP_APP_HEALTH_PATH` | `vnc.html` | what the gate's `/healthz` asks websockify for |
| `VNC_GEOMETRY` | `1920x1080` | the desktop's size |
| `VNC_DISPLAY` | not set | the X display number; not set, the entrypoint finds a free one |
| `OSP_COURSE_DIR` | `/course` | where a course's material is mounted, read-only |
| `OSP_SEED_COURSE` | `1` | copy the course's material into the working directory at start (never overwriting); `0` to skip |
| `OSP_SEED_LINK_MB` | `10` | course files larger than this (MB) are linked, not copied |
| `IGV_GENOME` | not set | the genome IGV opens; set, IGV starts with the session |
| `IGV_MEMORY` | `2g` | IGV's Java heap ceiling (`-Xmx`): a limit, not a reservation; keep it below the session's memory limit |
| `OSP_SEED_DESKTOP` | `1` | put the icons in `~/Desktop` at start (links, only the missing ones); `0` leaves `~/Desktop` alone |
| `OSP_JUPYTER` | `0` | `1` starts JupyterLab, at `/jupyter/` |
| `OSP_RSTUDIO` | `0` | `1` starts RStudio Server, at `/rstudio/` |
| `OSP_APP_USER` | `ospuser` | the user name added under `docker run --user <uid>:0` ([local-testing.md](local-testing.md#why---user)), and `USER` when there is no passwd entry |

`OSP_APP_SOCK_DIR` is set by `session-env.sh`.
