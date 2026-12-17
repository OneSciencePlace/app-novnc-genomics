# Setting up the Genomics Desktop in an OSP portal

We'll be building an app that gives you a Linux desktop in your browser tab,
running on the cluster, with a genomics tool set: a terminal with Snakemake,
Biopython, BLAST+, bedtools and samtools, IGV, and Firefox for NCBI's web
BLAST. This tutorial sets up a plain session; a course adds its own material
and a persistent home (the end of step 1).

This is an interactive app: it runs as a job, and while the job runs you
connect to it from the portal with a link.

*Creation steps, streamlined for a tutorial walk-through. The values below are
for the tutorial on Expanse; for another system, use its own system and
scheduler profile. What each value does is in [osp-portal.md](osp-portal.md).
*

## 0. Put the image on the system

Log in to the system (Expanse) and pull the image into a folder under your
home directory:

```bash
mkdir -p $HOME/singularity/novnc-genomics
cd $HOME/singularity/novnc-genomics
singularity pull oras://ghcr.io/onescienceplace/app-novnc-genomics-sif:latest
```

This makes `app-novnc-genomics-sif_latest.sif` in that folder.

## 1. Create the app

Navigate to the left-hand menu -> **Create** -> **App**.

You will be taken to the "Create App" form, where you can fill in the
following values.

| Form name | Value |
|---|---|
| App Name | `<username> Genomics Desktop` |
| App ID | `<username>.apps.tutorial.novnc-genomics.vnc.expanse` |
| App version | `0.1.0` |
| Summary | Genomics Desktop |
| App type | VNC |
| Container runtime | Singularity |
| Singularity runtime options | Singularity run |
| Scheduler profile | Add existing -> start typing "expanse" -> select and add "Expanse scheduler profile for ospdev" |
| Container image name | `$HOME/singularity/novnc-genomics/app-novnc-genomics-sif_latest.sif` |
| Available system | Expanse ospdev |
| Default system | Expanse ospdev |
| Input type | Form |
| **Parameters** | |
| -> Environment variables | `TMPDIR=${PWD}/tmp` |
| -> Container launch arguments | `--contain --pid --ipc --cleanenv --no-mount bind-paths,cwd --pwd ${PWD} --bind ${PWD}:${PWD}` |
| **Runtime resources** | |
| -> Memory | 6000 MBs |

The container launch arguments are OSP's interactive run profile: the session
starts in its job directory, with an empty home and `/tmp`. Copy them exactly.

Environment variables never go in the container launch arguments as `--env`:
each one goes in the **Environment variables** box under **Parameters**, as
`NAME=value`. `TMPDIR` puts large temporary files in the job
directory.

You don't set a port or a token: the portal and the proxy make both for each
job, as `OSP_APP_PORT` and the session token, when it is launched. Step 2 tells
the portal what name the app expects the token under.

**Optional settings.** Add them in the same **Parameters** -> **Environment
variables** box, as `NAME=value` (for example `VNC_GEOMETRY=1280x800`):

| Variable | Default | What it does |
|---|---|---|
| `VNC_GEOMETRY` | `1920x1080` | the size of the desktop, in pixels |
| `IGV_GENOME` | not set | the genome IGV opens at start (a path or an IGV genome ID); not set, IGV is only an icon on the desktop |
| `IGV_MEMORY` | `2g` | the most memory IGV may use; keep it well below the job's **Memory** (6000 MB above leaves room for the desktop, Snakemake and BLAST) |

**Firefox needs a persistent home.** With the launch arguments above, the
session's home is temporary and small, and the desktop has no **Firefox: NCBI
BLAST** icon: users paste sequences into
NCBI BLAST in their own browser, through noVNC's clipboard panel. Firefox
starts only when the app gives each user a home that lasts between sessions
(`--home <that user's folder>:/home/ospuser --pwd /home/ospuser`; see
app-kit's `web/README.md`, "A persistent home"), and NCBI's site needs a
compute node with internet access.

**For a course.** The course's app (one per course and term, with an ID such
as `<inst>-<course>-<term>`) adds to the launch arguments above:

- the persistent home, in place of `--pwd ${PWD} --bind ${PWD}:${PWD}`:
  `--home <the user's home folder>:/home/ospuser --pwd /home/ospuser`, with
  `TMPDIR` and `XDG_CACHE_HOME` in the home (app-kit's `web/README.md`);
- the course's material, read-only: `--bind <course folder>:/course:ro`. The
  desktop copies it into the home at start, never overwriting what is there
  (`OSP_SEED_COURSE`, `OSP_SEED_LINK_MB`; [how-it-works.md](how-it-works.md#the-genomics-desktop));
- `IGV_GENOME` set to a genome in that material, if the course uses IGV.

The course's own repository says what its folder holds and the values to use.

When all the above look OK, click **Save** at the bottom. You should get a
banner notification that the app was created and that you can now configure
the form.

## 2. Configure the app form

The app reads its session token from the environment variable `OSP_APP_TOKEN`.
Without this step the token never reaches it, and no **Connect** button
appears.

a) View the app you just saved, and click the **Configure app form** button.

b) At the top, move the selected tab name from **View** -> **Build**.

c) Edit the **Session token binding** element: set **Environment variable
name** to `OSP_APP_TOKEN`.

d) When finished, select **Save**.

## 3. Test run

At the top, move the selection from **Build** back to **View**.

Enter an Allocation ID, and choose a run time long enough for your session.

Then click **Submit**!

## 4. Connect

After submitting, the status page shows the job's progress. Possible statuses
include Staging, Processing inputs, Queued, Running, Finished, Failed.

Once the job is Running and the app has started, a **Connect** button
appears. Click it. The desktop appears in a new browser tab, with a terminal
open on the job directory (and IGV, if `IGV_GENOME` is set).

- **Closing the tab does not end the session.** Click **Connect** again to get back
  to your windows.
- **To end it,** choose **End session** in the box at the bottom right (which
  also shows the time left), or double-click **Log out** on the desktop and
  confirm, or send Ctrl+Alt+Del from noVNC's side menu. The job then shows
  Finished.
- **The session also ends** when the job's run time is up, or when you click
  **Terminate Job**.

## If something is wrong

- **No Connect button while the job is Running:** check step 2: the session
  token binding must name `OSP_APP_TOKEN`, exactly. Then submit a new job.
- **Connect opens a page that says only "403 Forbidden":** the app did not
  receive the session token, so it made up its own and refuses the link.
  Check step 2 the same way.
- **The job fails at once:** open **Output** and read the job's messages. A
  line starting `[session]`, `[supervise]` or `[app]` says what stopped it.
