# Building and testing app-novnc-genomics on your own computer

How to build the image from this repository and run it the way OSP does,
without GitHub or the registry. For what the pieces do, see
[how-it-works.md](how-it-works.md); for how OSP runs it, see
[osp-portal.md](osp-portal.md).

You need Docker, and Apptainer for the second half (Linux only; on a Mac or
Windows, use a Linux VM or a cluster login).

## Build

```bash
bash -n entrypoint.sh                  # a syntax check, before anything else
docker build -t app-novnc-genomics:dev .        # add --platform linux/amd64 on Apple Silicon
```

`web/` is not in this repository: the build copies the shared session files
from the kit image named on the first `FROM` line of the `Dockerfile`
(`ghcr.io/onescienceplace/app-kit`). Read the build log: a line starting
`[build] WARNING` means a session is likely to fail.

## Run with Docker

```bash
export OSP_APP_TOKEN=$(openssl rand -hex 32)
docker run --rm --user "$(id -u):$(id -g)" \
  -p 127.0.0.1:6080:6080 -v "$PWD:/data" \
  -e OSP_APP_PORT=6080 -e OSP_APP_BIND=0.0.0.0 -e OSP_APP_TOKEN \
  app-novnc-genomics:dev
```

Then open `http://localhost:6080/?token=$OSP_APP_TOKEN` (paste the value, not
the variable name).

- `-e OSP_APP_TOKEN` with no `=value` copies the token from your environment.
  Leave it out and the container makes its own token and
  prints the link.
- `-e OSP_APP_BIND=0.0.0.0` because Docker's `-p` cannot reach a container's
  loopback address. `-p 127.0.0.1:…` still publishes the port on your
  computer's loopback only.
- **Use `localhost`, not your computer's IP address.** The gate's cookie is
  marked `Secure`; browsers make an exception for `http://localhost` and drop
  the cookie on any other plain-`http` address, so every page would need
  `?token=` again. Over `localhost`, the cookie exchange, the redirect and the
  websocket behave as they will through OSP.

### With JupyterLab and RStudio

Add `-e OSP_JUPYTER=1 -e OSP_RSTUDIO=1` to either `docker run` line, and
run with `--user "$(id -u):0"`: RStudio Server looks your uid up by name, and
with group `0` the entrypoint adds a passwd entry (below). Open the
desktop's link first, then `http://localhost:6080/jupyter/` and
`http://localhost:6080/rstudio/` in new tabs. The start-up log has
`[app] JupyterLab starting ...`, `[app] RStudio starting ...` and the
router's line. Without the variables, those two addresses answer that the
program is not running.

### With a persistent home and a course

Firefox (NCBI BLAST, an icon on the desktop) starts only when the home is
persistent, and a course's material is copied in from `/course`
([how-it-works.md](how-it-works.md#the-genomics-desktop)). To try both under
Docker, give the container a folder as its home and working directory, and a
course folder (one prepared as the course's repository says) read-only:

```bash
mkdir -p student-home
docker run --rm --user "$(id -u):$(id -g)" \
  -p 127.0.0.1:6080:6080 -v "$PWD/student-home:/home/ospuser" \
  -e HOME=/home/ospuser -w /home/ospuser \
  -v "/path/to/prepared-course:/course:ro" \
  -e IGV_GENOME=/course/<a genome in it> \
  -e OSP_APP_PORT=6080 -e OSP_APP_BIND=0.0.0.0 -e OSP_APP_TOKEN \
  app-novnc-genomics:dev
```

The start-up log says `[course] from /course into /home/ospuser: ...` and
`[desktop] the home (/home/ospuser) is persistent`. Run it a second time with
the same folder: the course's files, the results and Firefox's profile are
still there, files are not copied again, and Firefox starts again. Under Apptainer the same is
`--home "$PWD/student-home:/home/ospuser" --pwd /home/ospuser` in place of
`--pwd "$PWD" --bind "$PWD:$PWD"` (app-kit's `web/README.md`, "A
persistent home").

### Why `--user`

Without `--user`, Docker runs the container as root, and anything it writes
into the bind-mounted folder is owned by `root` on your disk and needs `sudo` to
delete. `--user "$(id -u):$(id -g)"` makes the container write as you, which is
also how Apptainer always runs it.

To reclaim files a run as root left behind:

```bash
sudo chown -R "$(id -u):$(id -g)" .
```

The one side effect: your uid has no entry in the container's `/etc/passwd`, so
`whoami` fails and `ls -l` shows numbers. Nothing breaks (only code that calls
`getpwuid()` notices), and Apptainer makes the entry itself, so this never
happens on OSP. If you want a name locally:

```bash
# 1. Let the entrypoint add one. /etc/passwd is group-writable in this image,
#    so running with group 0 is enough. You become `ospuser`
#    (OSP_APP_USER changes the name).
docker run --rm --user "$(id -u):0" ...

# 2. Or show the container your own identity, keeping your own gid, so that
#    whoami returns your username.
docker run --rm --user "$(id -u):$(id -g)" \
  -v /etc/passwd:/etc/passwd:ro -v /etc/group:/etc/group:ro ...
```

## Run with Apptainer, as OSP does

Test the `.sif`, not just the Docker image: problems with a read-only file
system never show up under `docker run`. `apptainer build` from a saved image
needs neither root nor fakeroot.

```bash
docker save app-novnc-genomics:dev -o app-novnc-genomics.tar
apptainer build app-novnc-genomics.sif docker-archive://app-novnc-genomics.tar

export OSP_APP_TOKEN=$(openssl rand -hex 32)
export APPTAINERENV_OSP_APP_TOKEN="$OSP_APP_TOKEN"   # SingularityCE: SINGULARITYENV_OSP_APP_TOKEN
mkdir -p tmp
apptainer run \
  --contain --pid --ipc --cleanenv --no-mount bind-paths,cwd \
  --pwd "$PWD" --bind "$PWD:$PWD" \
  --env OSP_APP_PORT=6080 --env TMPDIR="$PWD/tmp" \
  app-novnc-genomics.sif
```

The flags on the `apptainer run` line are OSP's interactive run profile
([osp-portal.md](osp-portal.md#the-run-profile)). `APPTAINERENV_<NAME>` reaches
the container as `<NAME>`, even with `--cleanenv`.

To try a published image instead of your own build:

```bash
apptainer pull app-novnc-genomics.sif oras://ghcr.io/onescienceplace/app-novnc-genomics-sif:latest
```

On a cluster node, forward the port to your computer first
(`ssh -L 6080:127.0.0.1:6080 <node>`), then open the link on `localhost` as
above.

## Check that it ended properly

| How the session ended | Exit status |
|---|---|
| logged out of the desktop | `0` |
| Xvnc, fluxbox, websockify or the gate died or was killed | `1` |
| `docker stop`, `kill`, or a canceled job (SIGTERM) | `143` |
| Ctrl+C in the terminal that started it (SIGINT) | `130` |

Each time, nothing of the session should be left running:

```bash
ps -u "$USER" -o pid,comm | grep -E 'Xvnc|websockify|nginx|fluxbox|dbus-daemon|pcmanfm|xfce4-terminal|xfconfd|dconf|mousepad|java|firefox|jupyter|python|rserver|rsession|R$' || echo "nothing left"
```

The session's log names what ended it, in its last `[supervise]` line.

## Known problems

- **Apple Silicon.** The image is amd64 only. Under emulation the supervisor's
  start-up check can fail, because the process it checks shows up as the
  emulator rather than the program, and the session ends at once.
- **"/tmp/.X11-unix is not writable"**: another user made that folder with a
  narrow mode on a machine where `/tmp` is shared. Run under the profile above, where `/tmp` is the session's own.
