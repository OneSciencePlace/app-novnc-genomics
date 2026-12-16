# The shared session files (web/: the session contract, the token gate, the
# supervisor) come from the kit image, app-kit, rather than a copy kept in
# this repo: a fix to them reaches this image by bumping this line.
FROM ghcr.io/onescienceplace/app-kit:1.5.1@sha256:c8f58fe41317384813900c408fbd618c2f531c4e1a983405a61f223a226a255a AS kit

# The Python packages of requirements.txt (Snakemake, Biopython, JupyterLab
# and the notebook packages), in a venv. One of snakemake's
# dependencies (immutables) has no ready-built wheel for Python 3.14, so it is
# compiled here, in a stage of its own, and only /opt/venv goes into the image:
# no compiler in it. Same base image as below, so the venv's paths and Python
# match.
FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd AS venv
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        python3 python3-venv python3-dev gcc libc6-dev \
    && rm -rf /var/lib/apt/lists/*
COPY requirements.txt /tmp/requirements.txt
RUN python3 -m venv /opt/venv \
    && PIP_DISABLE_PIP_VERSION_CHECK=1 /opt/venv/bin/pip install --no-cache-dir \
        -r /tmp/requirements.txt

# The R packages of r-packages.txt, in a stage of its own for the same reason:
# Bioconductor packages are compiled from source, and only the site library
# goes into the image. R is Ubuntu's, at the same version as below. CRAN
# packages come from Posit Package Manager's snapshot of R_CRAN_DATE;
# Bioconductor's from release R_BIOC_VERSION, the one that goes with this R.
FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd AS rlib
ENV DEBIAN_FRONTEND=noninteractive
ARG R_VERSION=4.5.2-1ubuntu2
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        r-base-core="$R_VERSION" r-base-dev="$R_VERSION" \
        libcurl4-openssl-dev libssl-dev libxml2-dev zlib1g-dev libbz2-dev \
        liblzma-dev libdeflate-dev libzmq3-dev \
    && rm -rf /var/lib/apt/lists/*
ARG R_DISTRO=resolute
ARG R_CRAN_DATE=2026-12-01
ARG R_BIOC_VERSION=3.22
COPY r-packages.txt /tmp/r-packages.txt
COPY config/r/install-packages.R /tmp/install-packages.R
RUN R_DISTRO="$R_DISTRO" R_CRAN_DATE="$R_CRAN_DATE" R_BIOC_VERSION="$R_BIOC_VERSION" \
        Rscript /tmp/install-packages.R /tmp/r-packages.txt

FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd

ENV DEBIAN_FRONTEND=noninteractive

# Xvnc (the X server), noVNC (the browser client), websockify (the bridge
# between them), a small window manager, and the gate's two dependencies.
# bash is the entrypoint's shell (web/supervise.sh needs `wait -n`); it is in
# the base image already and listed so that stays true.
#
# feh is not optional scenery: fluxbox's default style carries a `background:`
# directive, which makes it shell out to fbsetbg, which needs one of feh /
# Esetroot / display / hsetroot to exist. With none of them installed fbsetbg
# pops its complaint up as an xmessage dialog ON THE DESKTOP -- the first
# thing a user sees through noVNC.
#
# The desktop on top of fluxbox, as in app-object-detection-novnc-pcmanfm:
# PCManFM draws the background and the launcher icons and provides the file
# windows; xfce4-terminal is the terminal (xterm stays as a fallback);
# dbus-daemon runs the session bus that GTK programs expect (the entrypoint
# starts it on a socket in the session directory; dbus-x11 because packages
# here expect it). An icon theme is not decoration: GTK programs without one
# draw blank squares. zenity asks before Log out ends the session.
# shared-mime-info, xdg-utils and desktop-file-utils: what decides which
# program opens a double-clicked file.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates bash \
        tigervnc-standalone-server tigervnc-common xauth \
        novnc websockify \
        fluxbox xterm x11-utils \
        feh \
        nginx-light gettext-base \
        pcmanfm xfce4-terminal \
        dbus-daemon dbus-x11 shared-mime-info xdg-utils desktop-file-utils zenity \
        adwaita-icon-theme papirus-icon-theme gnome-themes-extra librsvg2-common \
    && rm -rf /var/lib/apt/lists/*

# Warn at build if a package lacks what the entrypoint depends on (what the
# gate and the supervisor need is checked by the kit's check-deps.sh, once
# web/ is in place below). A warning, not a failed build: an
# image without them builds, and its sessions fail at start-up.
#   - Xvnc must listen for RFB on a Unix socket (rfbunixpath). TigerVNC's help
#     lists its parameters without the leading dash.
#   - websockify must listen on a Unix socket (--unix-listen).
#   - dbus-daemon runs the session bus on a socket the entrypoint names.
RUN Xvnc -help 2>&1 | grep -q rfbunixpath \
        || echo "[build] WARNING: Xvnc has no rfbunixpath option: sessions will not start" >&2; \
    websockify --help 2>&1 | grep -q -- '--unix-listen' \
        || echo "[build] WARNING: websockify has no --unix-listen option: sessions will not start" >&2; \
    command -v dbus-daemon >/dev/null \
        || echo "[build] WARNING: no dbus-daemon: the desktop's session bus will not start" >&2; \
    echo "[build] Xvnc, websockify and dbus-daemon checked"

# --- The genomics tools ------------------------------------------------------
#
# NCBI BLAST+ (makeblastdb, blastn), bedtools, and samtools (indexing genomes
# for IGV, cutting out a region's sequence for NCBI's web BLAST). Java 21 for
# IGV (IGV 2.19 requires 21; Ubuntu's build rather than the JDK bundled in
# IGV's own download, so it takes the distribution's fixes on a rebuild).
# mousepad: a text editor whose selections go to the clipboard, for copying a
# sequence out through noVNC. Versions pinned to Ubuntu 26.04's.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ncbi-blast+=2.16.0+ds-7 \
        bedtools=2.31.1+dfsg-3 \
        samtools=1.22.1-1 \
        openjdk-21-jre=21.0.13.1+2-1~26.04.1 \
        python3 python3-venv \
        mousepad \
        fontconfig fonts-dejavu-core \
        unzip gnupg \
    && rm -rf /var/lib/apt/lists/*

# The Python packages (requirements.txt), pinned, in a venv built in the
# `venv` stage above (no compiler in this image), on PATH. The venv also
# supplies the bare `python` the Snakefile's rules call (Ubuntu has only
# `python3`), and JupyterLab.
COPY --from=venv /opt/venv /opt/venv
# A UTF-8 locale (C.UTF-8 is built into glibc), for the terminal, pip's
# progress bars and R.
ENV PATH=/opt/venv/bin:$PATH \
    LANG=C.UTF-8
RUN snakemake --version && python -c 'import Bio; print("biopython", Bio.__version__)' \
    && jupyter-lab --version

# --- JupyterLab and RStudio (OSP_JUPYTER=1, OSP_RSTUDIO=1) --------------------
#
# R from Ubuntu, at the version the `rlib` stage built the R packages with,
# and the libraries those packages link to; then the packages themselves.
# RStudio Server is Posit's .deb (the build Posit lists for this Ubuntu),
# checked against its sha256. Its service files are not used: entrypoint.sh
# starts rserver as the session's user, on a Unix socket.
ARG R_VERSION=4.5.2-1ubuntu2
ARG RSTUDIO_VERSION=2026.11.1-204
ARG RSTUDIO_SHA256=9119d8a833dc3ffb12c27f66d9f42e35159fdf57da18c640608c82dfa3e8c1d2
ADD --checksum=sha256:${RSTUDIO_SHA256} \
    https://download2.rstudio.org/server/jammy/amd64/rstudio-server-${RSTUDIO_VERSION}-amd64.deb /tmp/rstudio-server.deb
RUN apt-get update && apt-get install -y --no-install-recommends \
        r-base-core="$R_VERSION" \
        libcurl4t64 libxml2-16 libdeflate0 libzmq5 \
        /tmp/rstudio-server.deb \
    && rm -rf /var/lib/apt/lists/* /tmp/rstudio-server.deb \
    && rm -rf /etc/systemd /etc/init.d/rstudio-server /lib/systemd/system/rstudio-server.service \
    && ln -sf /usr/lib/rstudio-server/bin/rserver /usr/local/bin/rserver
# osp-rstudio: runs rserver in the foreground and stops its R sessions with
# it. osp-rsession: starts each R session with the session's settings.
COPY config/r/osp-rstudio config/r/osp-rsession /usr/local/bin/
COPY --from=rlib /usr/local/lib/R/site-library /usr/local/lib/R/site-library
# Where install.packages() downloads from in a session.
COPY config/r/Rprofile.site /tmp/Rprofile.site
RUN cat /tmp/Rprofile.site >> /etc/R/Rprofile.site && rm /tmp/Rprofile.site \
    && missing=$(find /usr/local/lib/R/site-library -name '*.so' -exec ldd {} + 2>/dev/null | grep 'not found' | sort -u); \
    [ -z "$missing" ] || echo "[build] WARNING: R packages need libraries that are not installed: $missing" >&2; \
    Rscript -e 'for (p in c("IRkernel", "Biostrings", "GenomicRanges", "rtracklayer")) suppressPackageStartupMessages(library(p, character.only = TRUE))' \
    && echo "[build] R packages load"

# The R kernel for JupyterLab, for every user (/usr/local/share/jupyter).
RUN Rscript -e 'IRkernel::installspec(user = FALSE, displayname = "R")' \
    && jupyter kernelspec list

# osp-venv: a user's own Python environment and kernel (README.md); the
# desktop's JupyterLab and RStudio icons say where those open; and the
# router that sends /jupyter/ and /rstudio/ to them (entrypoint.sh).
COPY config/jupyter/osp-venv /usr/local/bin/osp-venv
COPY config/desktop/web-app-info /usr/local/bin/web-app-info
COPY config/router/router.conf.template /app/router/router.conf.template
RUN rserver --help 2>&1 | grep -q -- '--www-socket' \
        || echo "[build] WARNING: rserver has no --www-socket option: RStudio will not start" >&2; \
    echo "[build] rserver checked"

# IGV, the platform-independent build (Java comes from the package above),
# checked against its sha256. Its command port (TCP 60151, on by default) is
# turned off by the override file below.
ARG IGV_VERSION=2.19.9
ARG IGV_SHA256=733131d4537c7158b23c976cb57f2490afd609fc38153f4861bef88a36edf105
ADD --checksum=sha256:${IGV_SHA256} \
    https://data.broadinstitute.org/igv/projects/downloads/2.19/IGV_${IGV_VERSION}.zip /tmp/igv.zip
# igv.args's line for JIDE names a module (jide.common) and Windows packages
# that IGV's platform-independent build does not have on Linux; Java warns
# about each at every start. That line is dropped.
RUN unzip -q /tmp/igv.zip -d /opt \
    && mv /opt/IGV_${IGV_VERSION} /opt/igv \
    && rm /tmp/igv.zip \
    && sed -i '/=jide\.common/d' /opt/igv/igv.args \
    && if grep -q 'jide' /opt/igv/igv.args; then \
           echo "[build] WARNING: igv.args still names jide; IGV will warn at start" >&2; fi
COPY config/igv/prefs.properties /etc/xdg/igv/prefs.properties
COPY config/igv/igv /usr/local/bin/igv

# Firefox ESR from Mozilla's APT repository (Ubuntu's `firefox` package is a
# stub for the snap, which cannot run in a container), for NCBI's web BLAST
# on systems whose compute nodes reach the internet, in sessions with a
# persistent home. The repository's signing
# key is checked against Mozilla's published fingerprint before it is trusted.
ARG FIREFOX_VERSION=153.9.0esr~build1
ARG MOZILLA_FINGERPRINT=35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3
ADD https://packages.mozilla.org/apt/repo-signing-key.gpg /tmp/mozilla.asc
RUN install -d -m 0755 /etc/apt/keyrings \
    && export GNUPGHOME="$(mktemp -d)" \
    && gpg --batch --show-keys --with-colons /tmp/mozilla.asc \
        | awk -F: '$1=="fpr"{print $10; exit}' | grep -qx "$MOZILLA_FINGERPRINT" \
    && gpg --batch --dearmor < /tmp/mozilla.asc > /etc/apt/keyrings/packages.mozilla.org.gpg \
    && rm -rf "$GNUPGHOME" /tmp/mozilla.asc \
    && echo "deb [signed-by=/etc/apt/keyrings/packages.mozilla.org.gpg] https://packages.mozilla.org/apt mozilla main" \
        > /etc/apt/sources.list.d/mozilla.list \
    && apt-get update && apt-get install -y --no-install-recommends \
        firefox-esr="$FIREFOX_VERSION" \
    && rm -rf /var/lib/apt/lists/*
COPY config/firefox/policies.json /etc/firefox/policies/policies.json
# The desktop menu starts Firefox through this, which starts it only when the
# session's home is persistent (the profile, about 50 MB, does not fit in the
# run profile's small in-memory home) and clears a stale profile lock first.
COPY config/firefox/ncbi-blast-web /usr/local/bin/ncbi-blast-web

# fluxbox's menu, the fallback if PCManFM's desktop is not running. A user's
# own ~/.fluxbox/menu, made on first start, includes this file, so a change
# here reaches persistent homes too.
COPY config/fluxbox/fluxbox-menu /etc/X11/fluxbox/fluxbox-menu

# In that fallback, a left click on the background opens fluxbox's menu too
# (its default only hides it): from a Mac trackpad, a right click often does
# not reach the desktop through noVNC. ~/.fluxbox/keys is a copy of this file
# made on first start, not an include, so a home made before this change
# keeps its own bindings until the user deletes ~/.fluxbox/keys.
RUN sed -i 's/^OnDesktop Mouse1 :HideMenus$/OnDesktop Mouse1 :RootMenu\nOnDesktop Control Mouse1 :RootMenu/' /etc/X11/fluxbox/keys \
    && grep -qx 'OnDesktop Mouse1 :RootMenu' /etc/X11/fluxbox/keys

# The desktop's configuration, all of it system defaults in the standard
# (XDG) places, none of it copied into the home: it applies under any $HOME,
# and a persistent home takes a fix from a newer image. A user who changes a
# setting gets their own copy under ~/.config, which is read afterwards and
# wins.
#   - the launchers, in /usr/share/applications (the entrypoint links the
#     desktop's icons to them, so they too follow the image). Executable,
#     because PCManFM runs only an executable launcher from the desktop.
#   - mimeapps.list: which program opens which file type.
#   - libfm.conf: launchers start on a double click, without a question.
#   - pcmanfm.conf: the desktop's colors and the file windows' layout.
#   - gtk-3.0/settings.ini: theme, icons, no animations.
COPY config/desktop/applications/ /usr/share/applications/
COPY config/desktop/mimeapps.list /usr/share/applications/mimeapps.list
COPY config/desktop/libfm.conf /etc/xdg/libfm/libfm.conf
COPY config/desktop/pcmanfm.conf /etc/xdg/pcmanfm/default/pcmanfm.conf
COPY config/desktop/gtk-settings.ini /etc/xdg/gtk-3.0/settings.ini
# Log out: ends the session after asking (the Log out icon and menu entry).
COPY config/desktop/end-session /usr/local/bin/end-session
RUN chmod 0755 /usr/share/applications/osp-*.desktop \
    && chmod 0644 /usr/share/applications/mimeapps.list \
        /etc/xdg/libfm/libfm.conf /etc/xdg/pcmanfm/default/pcmanfm.conf \
        /etc/xdg/gtk-3.0/settings.ini \
    && chmod 0755 /etc/xdg/libfm /etc/xdg/pcmanfm /etc/xdg/pcmanfm/default /etc/xdg/gtk-3.0 \
    && update-desktop-database /usr/share/applications

# No bubblewrap sandbox for glycin. GTK loads every image (icons included)
# through glycin's loaders, which glycin runs inside a bwrap sandbox when a
# quick test says bwrap works. Under Apptainer the test passes but the real
# sandbox fails ("Can't bind mount /oldroot/ on /newroot/"), so no image
# loads, the icons are blank, and PCManFM aborts on the first missing icon,
# taking the desktop with it. With bwrap simply absent glycin still picks the
# sandbox, and every load fails everywhere. So /usr/bin/bwrap is replaced by
# a stand-in (config/desktop/bwrap) that fails the test with the message real
# bwrap gives where it cannot make a user namespace; glycin then runs its
# loaders unsandboxed, as it already does under Docker. glycin-loaders is the
# only package that uses bwrap.
COPY config/desktop/bwrap /usr/bin/bwrap
RUN chmod 0755 /usr/bin/bwrap

# Where a course's material is mounted, read-only, by the course's app
# definition (OSP_COURSE_DIR in entrypoint.sh). Nothing course-specific is in
# the image: the same image serves a one-off session and every course that
# uses these tools. Also: Java's package set-up leaves a performance file in
# /tmp, which the read-only image should not carry.
RUN mkdir -p /course && chmod 0755 /course \
    && rm -rf /tmp/hsperfdata_* /tmp/.cache

WORKDIR /app

# noVNC's landing page is vnc.html and it needs query parameters to connect on
# its own. The gate strips the query string after the token exchange, so bake
# the parameters into an index page instead of relying on the URL.
RUN printf '%s\n' \
      '<!doctype html><title>Remote desktop</title>' \
      '<meta http-equiv="refresh" content="0; url=vnc.html?autoconnect=true&resize=remote&reconnect=true">' \
      > /usr/share/novnc/index.html

# The X server needs this to exist before it can create its socket, and it
# will not create it itself as a non-root user.
RUN mkdir -p /tmp/.X11-unix && chmod 1777 /tmp/.X11-unix

# Read-only .sif, run as the invoking user: everything writable lives in /tmp
# or the working directory. XDG_RUNTIME_DIR is not set here: the entrypoint
# puts it inside the session directory.
ENV HOME=/tmp \
    XDG_CACHE_HOME=/tmp/.cache

# Branch B of the interactive contract: VNC has no URL-token auth, so the
# nginx gate owns OSP_APP_PORT and websockify sits behind it on a Unix socket.
# OSP_APP_TOKEN_NAME is deliberately NOT an ENV here. Its value is a parameter
# name, not a secret, but BuildKit's SecretsUsedInArgOrEnv check matches on
# the word TOKEN and warns. web/session-env.sh already defaults it to `token`.
# OSP_APP_BIND defaults to 127.0.0.1 in web/session-env.sh; a local
# `docker run -p` needs -e OSP_APP_BIND=0.0.0.0.
ENV OSP_APP_PORT=6080 \
    VNC_GEOMETRY=1920x1080
# VNC_DISPLAY is deliberately unset: entrypoint.sh walks :1, :2, ... for a
# free one, because display numbers are global to the node when /tmp is
# shared. Set it at run time only to demand a specific number.
EXPOSE 6080

# /etc/passwd group-writable so entrypoint can add an entry for the runtime uid
# when run as `--user "$(id -u):0"`. Harmless otherwise, and read-only under
# Apptainer, which supplies the entry itself.
RUN chmod g=u /etc/passwd /etc/group

COPY --from=kit /app/web/ /app/web/
RUN /app/web/check-deps.sh
COPY entrypoint.sh /app/entrypoint.sh
# Explicit modes. COPY preserves the build context's permissions, so a checkout
# made under a restrictive umask yields 0600/0700 files that the runtime user --
# `docker run --user`, or any user at all under Apptainer -- cannot even read.
# Git only tracks the exec bit, so this is not something the repo can guarantee.
# The kit's files arrive with their modes set.
RUN chmod -R a+rX /app /opt/igv /etc/xdg/igv /etc/firefox /usr/local/lib/R/site-library \
        /usr/local/share/jupyter \
    && chmod 0644 /etc/X11/fluxbox/fluxbox-menu /etc/R/Rprofile.site \
    && chmod 0755 /app/entrypoint.sh /usr/local/bin/igv /usr/local/bin/ncbi-blast-web \
        /usr/local/bin/end-session /usr/local/bin/osp-venv /usr/local/bin/web-app-info \
        /usr/local/bin/osp-rstudio /usr/local/bin/osp-rsession

# Setuid and setgid bits stripped, after the last package install.
RUN find / -xdev -perm /6000 -type f -exec chmod a-s {} + || true

# /data is a mount point. Make it writable by whoever runs the container, so a
# run without a bind mount still works for a non-root user.
RUN mkdir -p /data && chmod 1777 /data

WORKDIR /data

ENTRYPOINT ["/app/entrypoint.sh"]
