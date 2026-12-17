# app-novnc-genomics

A Linux desktop in a browser tab with a genomics tool set, for courses and
for one-off sessions. On the desktop:

- **icons** to double-click: Files, Terminal, Text Editor, IGV, Firefox
  (below) and Log out;
- **a terminal** with Snakemake, Biopython, NCBI BLAST+, bedtools and samtools;
- **IGV**, the Integrative Genomics Viewer;
- **Firefox**, opened on NCBI's web BLAST, in sessions with a persistent home
  (below) on a machine that can reach the internet;
- **a text editor**, for copying a sequence out through noVNC's clipboard;
- **a course's material**, when the course mounts it: copied into the working
  directory at start (below);
- **JupyterLab and RStudio**, when the app turns them on: each in a browser
  tab of its own, on the same session (below).

The image holds no course material. A course keeps its own (labs, data,
instructions) and its app definition binds it into each session; the same
image serves every course that uses these tools.

It is built on [app-novnc](https://github.com/OneSciencePlace/app-novnc). Its
desktop (fluxbox with PCManFM for the icons and file windows, a terminal, and
a session bus) follows the example worked out in
[app-object-detection-novnc-pcmanfm](https://github.com/OneSciencePlace/app-object-detection-novnc-pcmanfm);
[docs/how-it-works.md](docs/how-it-works.md#the-genomics-desktop) says what
was taken and what differs. This repository builds the image `ghcr.io/onescienceplace/app-novnc-genomics` and
its Apptainer copy, `ghcr.io/onescienceplace/app-novnc-genomics-sif`.

## Try it

You need Docker. In a terminal, from a folder you are happy to work in:

```bash
docker run --rm --user "$(id -u):$(id -g)" \
  -p 127.0.0.1:6080:6080 -e OSP_APP_BIND=0.0.0.0 \
  -v "$PWD:/data" \
  ghcr.io/onescienceplace/app-novnc-genomics:latest
```

`-v "$PWD:/data"` makes that folder the desktop's working directory, so what
you save there is still on your computer after the container stops.

Among the first lines it prints is one like this:

```
[session] entry path: /?token=3f9c…
```

Open `http://localhost:6080` followed by that path, for example
`http://localhost:6080/?token=3f9c…`. Use `localhost`, not your computer's
address. The desktop appears in the tab.

The token in that link is a password for this one session. The container made
it up because you did not give it one; anyone with the link can use the
desktop, so don't share it.

To stop, press Ctrl+C in the terminal, or log out of the desktop (below).

On a Mac with Apple Silicon, add `--platform linux/amd64`. The image is built
for Intel and AMD processors; under emulation it may fail to start.

## Using the desktop

- **Course material,** if the session has any, is in the working directory,
  where the terminal opens, with the course's own instructions.
- **The desktop's icons** (double-click) open a file window, a terminal, the
  text editor, IGV and Firefox, again if you close them. A file window opens
  on the working directory; double-clicking a text file there (a script,
  a FASTA, a TSV) opens it in the editor.
- **Closing the tab does not end the session.** Open the same link again and
  your windows are where you left them. This is on purpose: a dropped
  connection should not cost you your work.
- **To end the session:** **End session** in the box at the bottom right of
  the page (which also shows the time left), or double-click **Log out** and
  confirm.
- **Save your work in the working directory**, where the terminal opens. The
  home directory is private to the session and starts empty each time, unless
  the app is set up with a persistent home.
- **Firefox starts only in a session with a persistent home,** a home folder
  that lasts between sessions (the setup a course gives each student; see
  [docs/osp-app-setup.md](docs/osp-app-setup.md)). Its profile, about 50 MB,
  does not fit in the small temporary home an ordinary session has, so there
  its icon is not on the desktop (and `ncbi-blast-web`, typed in a terminal,
  shows a message instead). NCBI's website also needs the internet, which
  many cluster nodes lack. Without either, copy the sequence out through
  noVNC's clipboard panel (or download the file through the portal) and
  paste it into NCBI BLAST in your own browser.

## JupyterLab and RStudio

The image also has JupyterLab and RStudio Server. They are off unless the app
turns them on with `OSP_JUPYTER=1` and `OSP_RSTUDIO=1` (Settings, below).
Then each opens in a browser tab of its own, at the session's address with
its own path:

| | Address |
|---|---|
| the desktop | the session's link, as before |
| JupyterLab | the same address with the path `/jupyter/`, e.g. `http://localhost:6080/jupyter/` |
| RStudio | the same address with the path `/rstudio/`, e.g. `http://localhost:6080/rstudio/` |

Open the desktop's link first (it signs the browser in to the session), then
the other addresses in new tabs. Under Docker, RStudio needs a user name for
your uid: run with `--user "$(id -u):0"` ([docs/local-testing.md](docs/local-testing.md#why---user)). The desktop has a JupyterLab and an RStudio
icon that show the address. All three work in the same working directory, so
a file saved in one is there in the others.

- **JupyterLab** has a "Python 3" kernel with the image's Python packages
  (Biopython, Snakemake, pandas, matplotlib, seaborn, SciPy, plotly;
  `requirements.txt`) and an "R" kernel with its R packages. **File > Shut
  Down** stops JupyterLab only; the desktop carries on.
- **RStudio** has the image's R packages (`r-packages.txt`: ggplot2, dplyr,
  tidyr, readr, Biostrings, GenomicRanges, rtracklayer). It opens without a
  sign-in, in the working directory.
- **Python packages of your own:** run `osp-venv` in a terminal (the
  desktop's or JupyterLab's). It makes an environment, `mine` (or
  `osp-venv <name>`), that still sees the image's packages, and a kernel,
  "Python 3 (mine)", where `%pip install <package>` works. In a terminal:
  `source <its folder>/bin/activate`, then `pip install`. The environment is
  under `$TMPDIR` (the working directory when there is none), so it lasts as
  long as that folder; run `osp-venv <name>` again in each new session to get
  its kernel back. A package that adds to JupyterLab itself (a renderer or a
  widget) works only from the image, since JupyterLab loads those when it
  starts: plotly is in the image for that reason.
- **R packages of your own:** `install.packages("<name>")` in RStudio or the
  R kernel installs into your own R library, made at start: under the home
  when it lasts between sessions, otherwise under `$TMPDIR`, beside the
  `osp-venv` environments.
  Packages come ready-built from Posit Package Manager; the image has no
  compiler, so a package that has to be compiled (most Bioconductor packages
  not already in the image) does not install.
- Installing packages needs network access from the compute node, which many
  clusters do not give. Packages a whole class needs belong in
  `requirements.txt` or `r-packages.txt`, in a new release.

## On OSP

On OSP you start the app from the portal, which runs the container on a
cluster or cloud machine and gives you a private `https://` link to the
desktop. You don't run any commands, and the link works only for your session.
Everything else above applies the same way.

To set the app up in a portal yourself, follow
[docs/osp-app-setup.md](docs/osp-app-setup.md). How OSP runs the image (the
run options, the token) is in [docs/osp-portal.md](docs/osp-portal.md).

## A course's material

A course puts its material in a folder on the system (labs, data, its own
instructions) and its app definition binds that folder read-only at `/course`:
`--bind <folder>:/course:ro` (Apptainer) or `-v <folder>:/course:ro` (Docker).
At start the desktop copies it into the working directory:

- folders are made as real folders, so programs can write into them;
- files up to `OSP_SEED_LINK_MB` (10 MB) are copied; larger ones, such as
  genomes, are links to the read-only original;
- nothing that exists is overwritten, so with a persistent home students keep
  their edits and results, and a file they deleted comes back;
- names starting with a dot are left out.

The start-up log says what it did (`[course] from /course into ...: n copied,
n linked`). With nothing at `/course`, the desktop starts empty. A course
usually sets `IGV_GENOME` to a genome in its material, too.

## Changing this app

How a desktop app is put together from app-novnc, and the rules it keeps:
[docs/build-your-own.md](docs/build-your-own.md). What this one adds, and
why: [docs/how-it-works.md](docs/how-it-works.md#the-genomics-desktop). Build and
test it on your own computer: [docs/local-testing.md](docs/local-testing.md).

## Settings

Set these with `-e NAME=value` (Docker) or `--env NAME=value` (Apptainer). On
OSP, put them in the app form's **Parameters** -> **Environment variables**
box, as `NAME=value` ([docs/osp-app-setup.md](docs/osp-app-setup.md)).

| Variable | Default | What it does |
|---|---|---|
| `VNC_GEOMETRY` | `1920x1080` | the size of the desktop, in pixels |
| `OSP_APP_PORT` | `6080` | the port the desktop is served on |
| `OSP_COURSE_DIR` | `/course` | where a course's material is mounted (read-only) |
| `OSP_SEED_COURSE` | `1` | copy the course's material into the working directory at start; `0` leaves it only in `OSP_COURSE_DIR` |
| `OSP_SEED_LINK_MB` | `10` | course files larger than this (MB) are linked to the read-only original instead of copied |
| `IGV_GENOME` | not set | the genome IGV opens: a `.genome.json`, a FASTA with its `.fai`, or an IGV genome ID. Set, IGV starts with the session; not set, it is only on the desktop |
| `IGV_MEMORY` | `2g` | the most memory IGV may use; raise it for large data, but keep it below the session's memory limit |
| `OSP_SEED_DESKTOP` | `1` | put the icons on the desktop (`~/Desktop`) at start, never replacing a file of yours; `0` leaves `~/Desktop` alone |
| `OSP_JUPYTER` | `0` | `1` starts JupyterLab with the session, at `/jupyter/` |
| `OSP_RSTUDIO` | `0` | `1` starts RStudio Server with the session, at `/rstudio/` |

The full list is in [docs/how-it-works.md](docs/how-it-works.md#variables).

## More documentation

| Document | For |
|---|---|
| [docs/build-your-own.md](docs/build-your-own.md) | making your own app from this one: your program, your packages, the command it runs |
| [docs/local-testing.md](docs/local-testing.md) | building the image and running it on your own computer, with Docker or Apptainer |
| [docs/osp-app-setup.md](docs/osp-app-setup.md) | setting the app up in an OSP portal, step by step |
| [docs/osp-portal.md](docs/osp-portal.md) | how OSP runs the image: the run options, the token, versions |
| [docs/how-it-works.md](docs/how-it-works.md) | the design: the gate, the sockets, the session's processes |
| [OVERVIEW.md](OVERVIEW.md) | the short description shown to users |
| [app-kit](https://github.com/OneSciencePlace/app-kit) | the shared session files (`web/README.md`) |
| [app-template](https://github.com/OneSciencePlace/app-template) | the skeleton of a new OSP app |

## Files

| File | What it is |
|---|---|
| `Dockerfile` | the image: Ubuntu, TigerVNC, noVNC, websockify, the desktop (fluxbox, PCManFM, xfce4-terminal), the genomics tools, IGV, Firefox, JupyterLab, R and RStudio Server, and the shared session files from `app-kit` |
| `requirements.txt` | the Python packages, pinned: Snakemake, Biopython, JupyterLab and the notebook packages |
| `r-packages.txt` | the R packages, CRAN and Bioconductor; their versions are fixed by the snapshots named in the `Dockerfile` |
| `entrypoint.sh` | copies a mounted course's material into the working directory, starts the desktop, IGV, the web bridge, JupyterLab and RStudio when they are on, the router and the gate, and watches them |
| `config/` | what the image ships for IGV (preference overrides, launcher), Firefox (policies, launcher), the desktop (its icons, which program opens which file, PCManFM's and GTK's settings, `end-session`, `web-app-info`), fluxbox (its fallback menu), Jupyter (`osp-venv`), R (the package installer, `Rprofile.site`) and the router (its nginx configuration) |
| `.github/workflows/build-and-push.yml` | builds the image and its `.sif` on every commit to `main` and every release; the same file in every `app-*` repository |
| `docs/` | the documentation above |
