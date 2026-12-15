# Building your own desktop app on app-novnc

app-novnc is a plain desktop: a window manager (fluxbox) and a terminal
(xterm). To make a desktop app of your own, copy this repository and put your
program on the desktop. Everything else (the gate, the token, the sockets, the
workflow that publishes the image) stays as it is.

A complete example of a desktop app built this way, with a file manager, a
session bus, desktop icons and a command of its own:
[app-object-detection-novnc-pcmanfm](https://github.com/OneSciencePlace/app-object-detection-novnc-pcmanfm).

## 1. Copy the repository

```bash
git clone https://github.com/OneSciencePlace/app-novnc app-novnc-<software>
cd app-novnc-<software>
rm -rf .git && git init -b main
```

Name it `app-novnc-<software>`, with the program's own lowercase name, for
example `app-novnc-paraview` (OSP's naming conventions, in
[osp-conventions](https://github.com/OneSciencePlace/osp-conventions)).

## 2. Install your program

In the `Dockerfile`, add your program's packages to the `apt-get install`
line, or add a step of your own after it:

```dockerfile
RUN apt-get update && apt-get install -y --no-install-recommends \
        paraview \
    && rm -rf /var/lib/apt/lists/*
```

- **Install everything at build time.** On a cluster the image is read-only
  and the machine is often offline, so nothing can be downloaded when the
  program first runs: data, plugins, licenses' helper files.
- **Pin versions** where the package manager allows it, so the image builds
  the same way next month.
- A program that needs OpenGL needs Mesa too (`libgl1 libglx-mesa0
  libgl1-mesa-dri`).

## 3. Start it on the desktop

In `entrypoint.sh`, replace the `fluxbox` and `xterm` lines with your
program, started through the supervisor. It inherits `DISPLAY` and draws on
the same desktop:

```bash
# osp_spawn <role> <name> <program name as /proc/<pid>/comm shows it> -- <command>
osp_spawn leader paraview paraview -- env -u OSP_APP_TOKEN paraview
```

- **Role.** `leader`: its exiting with `0` is a log-out and ends the session
  normally. `critical`: its exiting ends the session with `1`. `helper`: it
  may exit without ending anything.
- **Keep a window manager** (as `critical`, or as the `leader`) if your
  program opens more than one window. Then make your program a `helper` or
  `critical`, and log-out stays fluxbox's **Exit**.
- **The third argument is the name the kernel reports** for the running
  program (`/proc/<pid>/comm`, at most 15 characters). Start the program and
  run `ps -o comm` to see it.
- **The program must stay in the foreground.** A launcher script that starts
  the real program and exits fails the supervisor's start-up check; start the
  long-running program directly.
- **Files the user saves** belong in the working directory (`$PWD`): open
  your program's file dialogs there. The home directory is empty every
  session.

## 4. Settings of your own

A setting users may change is an environment variable with a default in
`entrypoint.sh` (`: "${PARAVIEW_THEME:=dark}"`), documented in your README.
On OSP it is set in the app form's **Parameters** -> **Environment variables**
box, as `NAME=value` ([osp-app-setup.md](osp-app-setup.md)). Never put a secret in one.

## 5. Test it, publish it

1. Build and run it on your own computer, with Docker and then Apptainer
   under OSP's run profile: [local-testing.md](local-testing.md).
2. Put it on GitHub under `OneSciencePlace`: every push to `main` builds and
   publishes `ghcr.io/onescienceplace/<repository>` and its `.sif`.
3. Release it with a git tag, `v1.0.0` for the first.
4. Update `README.md` and `OVERVIEW.md` to say what your app is.
5. Ask OSP staff to add it to the portal.

## Keeping up with app-novnc

Your copy does not change when app-novnc does. The shared session files come
from the `app-kit` image named on the `Dockerfile`'s first line: to take a fix
to them, change that line to the new kit version and digest, rebuild and
release.
