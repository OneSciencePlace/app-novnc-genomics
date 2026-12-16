#!/bin/bash
# app-novnc-genomics - a genomics desktop in the browser. The nginx gate
# listens on the one TCP port, and everything behind it is a Unix socket in the
# session directory.
#
#   $OSP_APP_BIND:$OSP_APP_PORT     nginx gate
#   $OSP_APP_SOCK_DIR/app.sock      the router (nginx): sends each request on, by path
#   $OSP_APP_SOCK_DIR/novnc.sock    /          websockify + noVNC static files
#   $OSP_APP_SOCK_DIR/jupyter.sock  /jupyter/  JupyterLab (OSP_JUPYTER=1)
#   $OSP_APP_SOCK_DIR/rstudio.sock  /rstudio/  RStudio Server (OSP_RSTUDIO=1)
#   $OSP_APP_SOCK_DIR/vnc.sock      Xvnc (RFB)
#   $OSP_APP_SOCK_DIR/dbus.sock     the desktop's session bus
#
# The desktop (fluxbox + PCManFM + a terminal) and its session bus are as in
# app-object-detection-novnc-pcmanfm. This app is several processes, so the
# entrypoint stays and supervises them
# (web/supervise.sh) rather than exec'ing any one of them. bash, not sh, for
# `wait -n`.
set -eu
umask 077

# Bulk scratch directory. The scheduler usually hands us a TMPDIR pointing at a
# host path like /scratch/$USER/job.12345 -- and Apptainer does not necessarily
# bind it. Inside the container that path may not exist and the root
# filesystem is read-only, so `mkdir -p "$TMPDIR"` would die with "Read-only
# file system". Try the candidates in order and use the first one we can
# actually write to. Under the OSP run profile the app definition sets
# TMPDIR=<job directory>/tmp, which is bound and writable.
#
# Only bulk data goes here. Sockets and session state go in
# $OSP_APP_SOCK_DIR (created by session-env.sh under /tmp).
_pick_tmpdir() {
    for _d in "${TMPDIR:-}" /tmp "${HOME:-}"; do
        [ -n "$_d" ] || continue
        mkdir -p "$_d" 2>/dev/null || continue
        [ -w "$_d" ] || continue
        printf '%s' "$_d"
        return 0
    done
    return 1
}
_tmpdir_was="${TMPDIR:-}"
TMPDIR="$(_pick_tmpdir)" || {
    echo "[app] no writable scratch directory (tried TMPDIR, /tmp, HOME)" >&2
    exit 1
}
export TMPDIR
if [ -n "$_tmpdir_was" ] && [ "$_tmpdir_was" != "$TMPDIR" ]; then
    echo "[app] TMPDIR=$_tmpdir_was is not writable in this container; using $TMPDIR" >&2
fi

. /app/web/session-env.sh       # OSP_APP_PORT, OSP_APP_BIND, OSP_APP_TOKEN*, OSP_APP_SOCK_DIR
. /app/web/supervise.sh         # installs the cleanup trap before anything starts

: "${VNC_GEOMETRY:=1920x1080}"
# What the gate's /healthz asks websockify for: noVNC's client page.
export OSP_APP_HEALTH_PATH="${OSP_APP_HEALTH_PATH:-vnc.html}"

VNC_SOCK="$OSP_APP_SOCK_DIR/vnc.sock"
APP_SOCK="$OSP_APP_SOCK_DIR/app.sock"
NOVNC_SOCK="$OSP_APP_SOCK_DIR/novnc.sock"
JUPYTER_SOCK="$OSP_APP_SOCK_DIR/jupyter.sock"
RSTUDIO_SOCK="$OSP_APP_SOCK_DIR/rstudio.sock"
DBUS_SOCK="$OSP_APP_SOCK_DIR/dbus.sock"

# The session bus, PCManFM's single-instance socket and friends put their
# sockets here; it belongs to this session only.
XDG_RUNTIME_DIR="$OSP_APP_SOCK_DIR/run"
mkdir -p "$XDG_RUNTIME_DIR"
export XDG_RUNTIME_DIR

# HOME and XDG_CACHE_HOME: web/session-env.sh has already moved them off the
# image's /tmp defaults, per session.

# Every service below starts without OSP_APP_TOKEN in its environment
# (env -u): only the gate needs it, so the desktop, its terminal and anything
# the user runs never hold it.

# X only creates /tmp/.X11-unix when it is running as root, which we never
# are. Under Docker the Dockerfile pre-creates it; under Apptainer /tmp is the
# session's own (with the run profile) or the node's (without), and this is
# the line that matters. 1777 explicitly: umask 077 would otherwise make it
# 0700, and on a node-shared /tmp every other user's X server needs it too.
[ -d /tmp/.X11-unix ] || mkdir -m 1777 /tmp/.X11-unix 2>/dev/null || true
# If another user made it with a narrower mode, every display would fail and
# the walk below would end in a misleading "no free X display". Say why now.
if [ ! -w /tmp/.X11-unix ]; then
    echo "[novnc] /tmp/.X11-unix is not writable for uid $(id -u); the X server cannot start." >&2
    ls -ld /tmp/.X11-unix >&2 2>/dev/null || true
    exit 1
fi

# The MIT-MAGIC-COOKIE, in the session directory (0600 under umask 077).
XAUTHORITY="$OSP_APP_SOCK_DIR/Xauthority"
export XAUTHORITY
: > "$XAUTHORITY"
XAUTH_COOKIE="$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')"

# Try one display number. Returns 0 and sets VNC_DISPLAY on success, with Xvnc
# registered as the first (stopped-last) critical service.
#
# Xvnc listens for RFB only on $VNC_SOCK (0600, in a 0700 directory):
# -rfbport -1 turns the TCP listener off. -nolisten tcp and -nolisten local:
# X clients use the filesystem socket /tmp/.X11-unix/X<n> and the cookie.
#
# -SecurityTypes None: no VNC password; the browser reaches Xvnc through the
# gate.
try_display() {
    local d=":$1" i
    xauth -f "$XAUTHORITY" add "$d" . "$XAUTH_COOKIE" 2>/dev/null || return 1
    rm -f "$VNC_SOCK"

    osp_start Xvnc -- env -u OSP_APP_TOKEN Xvnc "$d" \
        -rfbunixpath "$VNC_SOCK" -rfbunixmode 0600 \
        -rfbport -1 \
        -nolisten tcp -nolisten local \
        -SecurityTypes None \
        -geometry "$VNC_GEOMETRY" \
        -depth 24 \
        -auth "$XAUTHORITY" \
        -AlwaysShared \
        -desktop "app-novnc-genomics"
    local pid=$OSP_PID

    # Wait for the display and the RFB socket rather than sleeping and hoping.
    # Bail out early if Xvnc has already died -- the "display taken" case.
    for (( i = 0; i < 100; i++ )); do
        if DISPLAY="$d" xdpyinfo >/dev/null 2>&1 && [ -S "$VNC_SOCK" ]; then
            VNC_DISPLAY="$d"
            osp_register critical Xvnc "$pid" Xvnc
            return 0
        fi
        osp_alive "$pid" || break
        sleep 0.1
    done
    kill -TERM -- "-$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    return 1
}

# X display numbers are global to the node unless /tmp is private: the lock
# (/tmp/.X<n>-lock) and the socket (/tmp/.X11-unix/X<n>) live in /tmp. Walk
# :1, :2, ... until one takes. Under the run profile the first one always
# does. Setting VNC_DISPLAY explicitly demands that exact number.
if [ -n "${VNC_DISPLAY:-}" ]; then
    try_display "${VNC_DISPLAY#:}" || {
        echo "[novnc] display ${VNC_DISPLAY} is not available" >&2
        exit 1
    }
else
    _n=1
    until try_display "$_n"; do
        _n=$((_n + 1))
        [ "$_n" -le 64 ] || {
            echo "[novnc] no free X display between :1 and :64" >&2
            exit 1
        }
    done
fi

export DISPLAY="$VNC_DISPLAY"
echo "[novnc] Xvnc ready on $VNC_DISPLAY (rfb unix:$VNC_SOCK)"

# --- The genomics desktop ----------------------------------------------------
#
# Settings (environment variables; on OSP, the app form's Parameters ->
# Environment variables box). None of them names a course: a course's app
# definition sets them, and binds the course's folder read-only at
# $OSP_COURSE_DIR.
#   OSP_COURSE_DIR     where a course's material is mounted (default /course).
#   OSP_SEED_COURSE    1 (default): copy it into the working directory. 0: don't.
#   OSP_SEED_LINK_MB   files larger than this many MB (default 10) are linked
#                      to the read-only original instead of copied.
#   IGV_GENOME         a genome for IGV: a .genome.json, a FASTA (with its .fai)
#                      or an IGV genome ID. Set, IGV starts with the session on
#                      it; not set, IGV is only on the menu.
#   IGV_MEMORY         IGV's Java heap ceiling (default 2g). A ceiling, not a
#                      reservation; keep it below the session's memory limit.
#   OSP_SEED_DESKTOP   1 (default): put the launcher icons on the desktop
#                      (~/Desktop). 0: leave ~/Desktop alone.
#   OSP_JUPYTER        1: start JupyterLab with the session, at <link>/jupyter/.
#                      0 (default): don't.
#   OSP_RSTUDIO        1: start RStudio Server with the session, at
#                      <link>/rstudio/. 0 (default): don't.
: "${OSP_COURSE_DIR:=/course}"
: "${OSP_SEED_COURSE:=1}"
: "${OSP_SEED_LINK_MB:=10}"
: "${IGV_GENOME:=}"
: "${IGV_MEMORY:=2g}"
: "${OSP_SEED_DESKTOP:=1}"
: "${OSP_JUPYTER:=0}"
: "${OSP_RSTUDIO:=0}"
export IGV_GENOME IGV_MEMORY

# No Python packages from a home directory: Python would put a home's user
# site (~/.local/lib/python3.14) ahead of the image's packages, for the
# terminal, Snakemake and every Jupyter kernel. A user's own packages go in an
# environment of their own (osp-venv), as in app-jupyter.
export PYTHONNOUSERSITE=1

# Jupyter's own directories, in the session directory as in app-jupyter (the
# runtime directory holds the kernels' connection files and ipc sockets).
# Exported before the desktop starts, so osp-venv in the desktop's terminal
# registers its kernel where this session's JupyterLab finds it.
if [ "$OSP_JUPYTER" = 1 ]; then
    JUPYTER_BASE="$OSP_APP_SOCK_DIR/jupyter"
    mkdir -p "$JUPYTER_BASE"
    export JUPYTER_CONFIG_DIR="$JUPYTER_BASE/config" \
           JUPYTER_DATA_DIR="$JUPYTER_BASE/data" \
           JUPYTER_RUNTIME_DIR="$JUPYTER_BASE/runtime" \
           IPYTHONDIR="$JUPYTER_BASE/ipython"
    if [ "${MPLCONFIGDIR:-}" = "" ]; then
        export MPLCONFIGDIR="$XDG_CACHE_HOME/matplotlib"
    fi
fi

# No accessibility bus in this desktop (no screen reader). Without these, GTK
# programs (Firefox, mousepad) would start one of their own (at-spi), outside
# the session bus below, or complain that they cannot.
export NO_AT_BRIDGE=1 GTK_A11Y=none

# Snakemake asks for the user's name (Python's getpass.getuser(): USER or
# LOGNAME, then the passwd entry) and stops without one. Under Docker with a
# --user whose group is not 0 there is no passwd entry (web/session-env.sh can
# add one only when /etc/passwd is writable), so give the name here.
if [ -z "${USER:-}" ]; then
    USER="$(id -un 2>/dev/null)" || USER="${OSP_APP_USER:-ospuser}"
fi
: "${LOGNAME:=$USER}"
export USER LOGNAME

# Seed the course's material into the working directory: whatever is missing is put there, nothing that
# exists is overwritten, so a student's edits and results survive the next
# session in the same folder (a persistent home), and a deleted file comes
# back. Folders are made as real folders, so programs can write into them.
# Files up to OSP_SEED_LINK_MB are copied, to be read and changed; larger ones
# (genomes, annotations) are links to the read-only original, so a session
# does not copy hundreds of MB. Names starting with a dot are skipped.
seed_course() {
    local src=$1 dst=$2 limit rel size n_copied=0 n_linked=0 n_failed=0
    limit=$(( OSP_SEED_LINK_MB * 1024 * 1024 ))
    while IFS= read -r rel; do
        rel=${rel#./}
        if [ -e "$dst/$rel" ] || [ -L "$dst/$rel" ]; then
            continue
        elif [ -L "$src/$rel" ] && [ -d "$src/$rel" ]; then
            ln -s "$src/$rel" "$dst/$rel" && n_linked=$((n_linked + 1)) || n_failed=$((n_failed + 1))
        elif [ -d "$src/$rel" ]; then
            mkdir -p "$dst/$rel" || n_failed=$((n_failed + 1))
        else
            size=$(stat -L -c %s "$src/$rel" 2>/dev/null) || size=0
            if [ "$size" -gt "$limit" ]; then
                ln -s "$src/$rel" "$dst/$rel" && n_linked=$((n_linked + 1)) || n_failed=$((n_failed + 1))
            else
                cp -L "$src/$rel" "$dst/$rel" && n_copied=$((n_copied + 1)) || n_failed=$((n_failed + 1))
            fi
        fi
    done < <(cd "$src" && find . -mindepth 1 -name '.*' -prune -o -print)
    echo "[course] from $src into $dst: $n_copied copied, $n_linked linked, $n_failed failed (existing files kept)"
    [ "$n_failed" -eq 0 ]
}
if [ "$OSP_SEED_COURSE" = 1 ] && [ -d "$OSP_COURSE_DIR" ] \
        && [ -n "$(ls -A "$OSP_COURSE_DIR" 2>/dev/null)" ]; then
    if [ ! -w "$PWD" ]; then
        echo "[course] $PWD is not writable; the course material is only in $OSP_COURSE_DIR" >&2
    else
        seed_course "$OSP_COURSE_DIR" "$PWD" \
            || echo "[course] some files could not be put in $PWD (above)" >&2
    fi
fi
if ncbi-blast-web --check; then
    _home_persistent=1
    echo "[desktop] the home ($HOME) is persistent: Firefox (NCBI BLAST) is on the desktop"
else
    _home_persistent=0
    echo "[desktop] the home ($HOME) is not persistent: Firefox will not start; NCBI BLAST through the user's own browser"
fi

# R's own library for the user (R_LIBS_USER): where install.packages() puts
# packages. With a persistent home, R's default, under the home. Otherwise the
# home is small and lasts one session, so the library goes under $TMPDIR, the
# job directory under the run profile, as osp-venv's environments do (R's
# default when TMPDIR is the container's own /tmp). Made when missing, so
# install.packages() uses it without asking.
if [ "$OSP_JUPYTER" = 1 ] || [ "$OSP_RSTUDIO" = 1 ]; then
    case "$_home_persistent:${TMPDIR:-}" in
        0:/tmp|0:/tmp/|0:|1:*) ;;
        *) R_LIBS_USER="$TMPDIR/osp-R-library"; export R_LIBS_USER ;;
    esac
    _rlib=$(Rscript -e 'cat(path.expand(strsplit(Sys.getenv("R_LIBS_USER"), ":")[[1]][1]))' 2>/dev/null) || _rlib=
    if [ -n "$_rlib" ]; then
        if mkdir -p "$_rlib" 2>/dev/null; then
            echo "[r] R packages a user installs go in $_rlib"
        else
            echo "[r] $_rlib cannot be made; install.packages() will ask where to install" >&2
        fi
    fi
fi

# The desktop's icons: links in ~/Desktop to the image's launchers in
# /usr/share/applications, so they follow the image (a persistent home keeps
# links, not old copies). Only missing ones are made: a file of the user's
# with the same name is kept, and a deleted icon comes back next session.
# Firefox's only in a persistent home, where it can start. Everything else
# about the desktop is system defaults in /etc/xdg, never put in the home.
if [ "$OSP_SEED_DESKTOP" = 1 ]; then
    _launchers="files terminal text-editor igv"
    [ "$_home_persistent" = 1 ] && _launchers="$_launchers firefox"
    [ "$OSP_JUPYTER" = 1 ] && _launchers="$_launchers jupyter"
    [ "$OSP_RSTUDIO" = 1 ] && _launchers="$_launchers rstudio"
    _launchers="$_launchers logout"
    if mkdir -p "$HOME/Desktop" 2>/dev/null; then
        # PCManFM orders the icons by date (pcmanfm.conf); each link gets a
        # date of its own, in this order, so Log out comes last.
        _n=0
        for _l in $_launchers; do
            _n=$((_n + 1))
            _f="$HOME/Desktop/osp-$_l.desktop"
            [ -e "$_f" ] || [ -L "$_f" ] && continue
            ln -s "/usr/share/applications/osp-$_l.desktop" "$_f" 2>/dev/null \
                && touch -h -d "@$((946684800 + _n * 60))" "$_f" 2>/dev/null || true
        done
    else
        echo "[desktop] $HOME/Desktop cannot be made; no icons on the desktop" >&2
    fi
fi

# The session bus. GTK programs and Firefox expect one. On a filesystem socket
# in the session directory. Started after DISPLAY is set, because services it starts take their
# environment from it. A helper: the desktop works without it.
osp_spawn helper dbus dbus-daemon -- env -u OSP_APP_TOKEN dbus-daemon --session --nofork \
    --address="unix:path=$DBUS_SOCK"
for (( _i = 0; _i < 50; _i++ )); do
    [ -S "$DBUS_SOCK" ] && break
    sleep 0.1
done
# Exported even if the bus did not come up: with no address at all, GLib and
# libdbus would start a bus of their own through dbus-launch, on exactly the
# kind of socket avoided above.
DBUS_SESSION_BUS_ADDRESS="unix:path=$DBUS_SOCK"
export DBUS_SESSION_BUS_ADDRESS
if [ -S "$DBUS_SOCK" ]; then
    echo "[desktop] session bus on unix:$DBUS_SOCK"
else
    echo "[desktop] no session bus; the desktop carries on without one" >&2
fi

# The window manager. fluxbox is the session leader: quitting it (the Log out
# icon, end-session, the menu's Log out) is a normal log-out and ends the
# session with status 0. Its own chatter (on a fresh home it lists every
# default it fills in, about 150 lines) goes to a file in the session
# directory, not the job log. end-session finds it through leader.pid.
osp_spawn leader fluxbox fluxbox -- env -u OSP_APP_TOKEN fluxbox -log "$OSP_APP_SOCK_DIR/fluxbox.log"
printf '%s\n' "$OSP_PID" > "$OSP_APP_SOCK_DIR/leader.pid"

# PCManFM draws the background and the icons, and is the single instance that
# every later `pcmanfm` (a file window) hands its window to, over a socket in
# $XDG_RUNTIME_DIR. Everything started from the desktop inherits this
# token-free environment and the working directory.
osp_spawn helper desktop pcmanfm -- env -u OSP_APP_TOKEN pcmanfm --desktop --profile default

# A terminal in the working directory, placed right of the desktop's icons so
# they stay in view (no file window is opened at the start for the same
# reason: the Files icon opens one). IGV too, when IGV_GENOME says what to
# open: a local genome needs no download, so it works offline (with no genome,
# IGV would try to download hg19). Both are helpers: closing them does not
# end the session, and the desktop starts them again. Firefox is not started
# here: NCBI's web BLAST needs the internet, which not every compute node has;
# its icon is on the desktop when the home is persistent
# (config/firefox/ncbi-blast-web says why).
osp_spawn helper terminal xfce4-terminal -- env -u OSP_APP_TOKEN xfce4-terminal --disable-server \
    --working-directory="$PWD" --geometry=100x30+160+60
if [ -n "$IGV_GENOME" ]; then
    osp_spawn helper igv java -- env -u OSP_APP_TOKEN igv
fi

# websockify serves the noVNC client AND bridges the websocket to Xvnc, Unix
# socket to Unix socket. Everything the browser fetches comes through the gate.
#
# Its TMPDIR is the session directory, not the job directory: websockify is
# Python and uses multiprocessing, whose default start method since Python
# 3.14 is a "forkserver" listening on a Unix socket in Python's temporary
# directory -- which follows TMPDIR, the job directory on shared storage under
# the run profile. websockify keeps no bulk data, so nothing is lost by
# keeping its temporary files in /tmp.
osp_spawn critical websockify websockify -- env -u OSP_APP_TOKEN TMPDIR="$OSP_APP_SOCK_DIR" websockify \
    --web=/usr/share/novnc \
    --unix-listen="$NOVNC_SOCK" --unix-listen-mode=0600 \
    --unix-target="$VNC_SOCK"

# --- JupyterLab and RStudio ---------------------------------------------------
#
# Each on a Unix socket of its own, reached through the router below at
# /jupyter/ and /rstudio/. Both are helpers: shutting one down (JupyterLab's
# File > Shut Down, RStudio's Quit) ends only that program; the desktop and
# the other carry on. Both start in the working directory.

# JupyterLab: as in app-jupyter's entrypoint.sh (its own token off behind the
# gate, kernels on ipc sockets, websocket URLs built for https), with
# base_url /jupyter/.
if [ "$OSP_JUPYTER" = 1 ]; then
    osp_spawn helper jupyter jupyter-lab -- env -u OSP_APP_TOKEN jupyter-lab \
        --ServerApp.sock="$JUPYTER_SOCK" \
        --ServerApp.sock_mode=0600 \
        --ServerApp.base_url=/jupyter/ \
        --ServerApp.root_dir="$PWD" \
        --IdentityProvider.token= \
        --ServerApp.allow_root=True \
        --ServerApp.open_browser=False \
        --ServerApp.allow_remote_access=True \
        --ServerApp.trust_xheaders=True \
        --KernelManager.transport=ipc \
        --ServerApp.terminado_settings="{'shell_command': ['/bin/bash']}"
    : > "$OSP_APP_SOCK_DIR/jupyter.on"     # the router's sign that it is on
    echo "[app] JupyterLab starting on unix:$JUPYTER_SOCK, at /jupyter/"
fi

# RStudio Server, run as the session's user with RStudio's own sign-in off
# (auth-none) behind the gate, for whatever uid the session runs as
# (auth-minimum-user-id=0: RStudio otherwise refuses uids below 1000).
# Everything it writes for the server goes in the session directory: its data
# directory, pid file, database (SQLite) and the key for its cookies, made new
# for each session. rsession, the R session
# it starts, keeps the user's RStudio settings under ~/.config and
# ~/.local/share as usual, and starts in the working directory.
if [ "$OSP_RSTUDIO" = 1 ] && ! getent passwd "$(id -u)" >/dev/null 2>&1; then
    # rserver looks the user up by name. Apptainer always supplies the entry;
    # under Docker, --user <uid>:0 lets web/session-env.sh add one.
    echo "[app] RStudio not started: uid $(id -u) has no passwd entry (under Docker, run with --user \"\$(id -u):0\")" >&2
elif [ "$OSP_RSTUDIO" = 1 ]; then
    RS_DIR="$OSP_APP_SOCK_DIR/rstudio"
    mkdir -p "$RS_DIR/data" "$RS_DIR/db"
    printf 'provider=sqlite\ndirectory=%s\n' "$RS_DIR/db" > "$RS_DIR/database.conf"
    od -An -tx1 -N32 /dev/urandom | tr -d ' \n' > "$RS_DIR/secure-cookie-key"
    printf 'session-default-working-dir=%s\nsession-default-new-project-dir=%s\n' \
        "$PWD" "$PWD" > "$RS_DIR/rsession.conf"
    # rserver starts R sessions with an environment of its own making; these
    # settings are added to it by osp-rsession (config/r/osp-rsession): R's
    # temporary files under $TMPDIR, the user's R library chosen above, the
    # session's Python and cache settings, and the UTF-8 locale.
    {
        printf 'TMPDIR=%s\n' "$TMPDIR"
        printf 'XDG_CACHE_HOME=%s\n' "$XDG_CACHE_HOME"
        printf 'PYTHONNOUSERSITE=1\n'
        printf 'LANG=%s\n' "${LANG:-C.UTF-8}"
        [ -z "${R_LIBS_USER:-}" ] || printf 'R_LIBS_USER=%s\n' "$R_LIBS_USER"
    } > "$RS_DIR/rsession-env"
    # osp-rstudio runs rserver and stops it with its R sessions
    # (config/r/osp-rstudio).
    osp_spawn helper rstudio osp-rstudio -- env -u OSP_APP_TOKEN osp-rstudio \
        --server-user="$USER" \
        --auth-none=1 \
        --auth-minimum-user-id=0 \
        --server-daemonize=0 \
        --www-socket="$RSTUDIO_SOCK" \
        --www-root-path=/rstudio \
        --server-pid-file="$RS_DIR/rserver.pid" \
        --server-data-dir="$RS_DIR/data" \
        --database-config-file="$RS_DIR/database.conf" \
        --secure-cookie-key-file="$RS_DIR/secure-cookie-key" \
        --rsession-config-file="$RS_DIR/rsession.conf" \
        --rsession-path=/usr/local/bin/osp-rsession \
        --rsession-which-r=/usr/bin/R
    : > "$OSP_APP_SOCK_DIR/rstudio.on"     # the router's sign that it is on
    echo "[app] RStudio starting on unix:$RSTUDIO_SOCK, at /rstudio/"
fi

# The router: on app.sock, the socket the gate forwards to, it sends /jupyter/
# and /rstudio/ to their programs and everything else to websockify. Its
# configuration is rendered into the session directory; only the two names
# listed are replaced.
ROUTER_DIR="$OSP_APP_SOCK_DIR/router"
mkdir -p "$ROUTER_DIR"
OSP_APP_SOCK_DIR="$OSP_APP_SOCK_DIR" ROUTER_DIR="$ROUTER_DIR" \
    envsubst '${OSP_APP_SOCK_DIR} ${ROUTER_DIR}' \
    < /app/router/router.conf.template > "$ROUTER_DIR/nginx.conf"
osp_spawn critical router nginx -- env -u OSP_APP_TOKEN nginx -e stderr -c "$ROUTER_DIR/nginx.conf"

# Do not start the gate until websockify and the router are accepting
# connections, or the first request gets a 502.
_i=0
until [ -S "$NOVNC_SOCK" ] && [ -S "$APP_SOCK" ] && python3 -c '
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.settimeout(1)
s.connect(sys.argv[1])
s = socket.socket(socket.AF_UNIX)
s.settimeout(1)
s.connect(sys.argv[2])' "$NOVNC_SOCK" "$APP_SOCK" 2>/dev/null; do
    _i=$((_i + 1))
    [ "$_i" -lt 100 ] || { echo "[novnc] websockify or the router did not start" >&2; exit 1; }
    sleep 0.1
done
echo "[novnc] websockify on unix:$NOVNC_SOCK -> unix:$VNC_SOCK"
echo "[router] on unix:$APP_SOCK: / -> noVNC, /jupyter/ -> JupyterLab, /rstudio/ -> RStudio"

# The gate. token-gate.sh execs nginx, so the registered pid is nginx's.
osp_spawn critical gate nginx -- /app/web/token-gate.sh

osp_supervise
