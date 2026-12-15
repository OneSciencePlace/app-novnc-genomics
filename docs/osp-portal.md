# How OSP runs app-novnc-genomics

For people who write the Tapis app definition, maintain the launcher, or
release the image. To build and try the image yourself, see
[local-testing.md](local-testing.md); for the design, see
[how-it-works.md](how-it-works.md).

## The path from the portal to the desktop

```
browser ──https──▶ Satellite proxy ──reverse SSH tunnel──▶ 127.0.0.1:OSP_APP_PORT on the node
                                                            (the gate, inside the container)
```

1. A user starts the app on an OSP site. The portal submits a Tapis job for
   the app's definition, which names the image (`<version>@sha256:<digest>`),
   the system and the run options.
2. On the node, the launcher (`tapis_osp_scripts`) starts the container with
   the session's token in its environment and opens a reverse SSH tunnel from
   the node's `127.0.0.1:OSP_APP_PORT` to a Satellite proxy. It should hand
   out the link only once the gate's `/healthz` answers `200`
   ([below](#readiness-and-the-end-of-a-session)).
3. The user gets
   `https://<session-label>.<sat-id>.sat.<domain>/?token=<token>`. The Satellite
   proxy holds the TLS certificate; the gate lets the browser in and passes it through to noVNC.

The container never sees TLS; its one TCP port is on the node's loopback
address, where the tunnel connects.

## The run profile

The flags go, unchanged, into the Tapis app definition (the owning module's
`tapis/apps/`, or `site-<osp-site>/tapis/apps/` for an app of one OSP site).
They are never built into the image. `${JobWorkingDir}` is Tapis's macro for the
job directory.

In the portal's app form, the flags go in **Parameters** -> **Container launch
arguments**, with `${PWD}` for the job directory (the launcher starts the
container there), and every environment variable goes in **Parameters** ->
**Environment variables**, as `NAME=value`, never as `--env` in the launch
arguments ([osp-app-setup.md](osp-app-setup.md)).

**Apptainer / Singularity**, interactive:

```
--contain --pid --ipc --cleanenv --no-mount bind-paths,cwd --pwd ${JobWorkingDir} --bind ${JobWorkingDir}:${JobWorkingDir}
```

with these values passed to the container (what the app definition and the
launcher must do; the image relies on it):

| Variable | How | Value |
|---|---|---|
| `OSP_APP_TOKEN` | made by the portal for each job; the app form's **Session token binding** names it `OSP_APP_TOKEN`. On the node, **environment only**: `APPTAINERENV_OSP_APP_TOKEN` and `SINGULARITYENV_OSP_APP_TOKEN` | a new token per session, at most 200 characters of `A-Z a-z 0-9 . _ ~ -` |
| `OSP_APP_PORT` | made by the portal and the launcher for each job; not set in the form | the port the tunnel connects to (≥ 1024) |
| `TMPDIR` | **Parameters** -> **Environment variables** | `${PWD}/tmp` in the form (`${JobWorkingDir}/tmp`) |
| `OSP_APP_TOKEN_NAME` | **Parameters** -> **Environment variables**, optional | the URL parameter the token arrives in; default `token` |
| `OSP_APP_BIND` | not passed | the image defaults to `127.0.0.1`, where the tunnel connects |

The token is passed in the environment only. The launcher also unsets
`APPTAINER_BIND`, `APPTAINER_BINDPATH`, `SINGULARITY_BIND` and
`SINGULARITY_BINDPATH`.

What a system adds (GPUs, a license path) goes in its app definition beside
the profile.

**Docker** (planned; not yet used on OSP):

```
--user <uid>:<gid> --cap-drop ALL --security-opt no-new-privileges --ipc private
--pids-limit <n> --memory <budget>
```

on a network of the job's own, with `OSP_APP_BIND=0.0.0.0`, a fixed
`OSP_APP_PORT` and the token in the job's `--env-file`.

Adding the profile to an existing Tapis app, or changing it, makes a new app
version; so does a new image digest (osp-conventions, "Versions").

## Readiness and the end of a session

- **Ready:** `GET /healthz` on the gate is not behind the token. It answers
  `503` until websockify answers on its socket, then `200` `ok`. It returns
  nothing from the desktop. The launcher should hand out the link only after
  a `200`.
- **Ended:** the container's exit status says how.

  | Exit status | Meaning |
  |---|---|
  | `0` | the user logged out of the desktop |
  | `1` | Xvnc, fluxbox, websockify or the gate died |
  | `143` | the job was canceled (SIGTERM) |

- **Closing the browser tab** ends nothing: the session keeps running until
  the user logs out, the job is canceled, or the job's time runs out.
- **Logs:** each service's output reaches the job's stderr with a `[name] `
  prefix. The token never appears in it, unless the container had to make its
  own token because none was passed.

## Images and versions

| Image | What it is | Pinned by |
|---|---|---|
| `ghcr.io/onescienceplace/app-novnc-genomics` | the Docker (OCI) image | Docker app definitions; a child image's `FROM` |
| `ghcr.io/onescienceplace/app-novnc-genomics-sif` | the Apptainer `.sif`, an ORAS artifact | Apptainer app definitions |

The two have different digests. App definitions pin `<version>@sha256:<digest>`,
never `latest`. Versions are semver from `1.0.0`; a release is a git tag
`v<version>`. A rebuild, a release included, is a new digest.
