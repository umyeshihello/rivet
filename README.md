# Rivet

Rivet is a standalone, rootless container engine for Linux x86-64. All executable project code is GNU assembly in Intel syntax, including the CLI, runtime, filesystem and archive handling, integration driver and sample workload. The binary starts at `_start` and calls the Linux kernel directly. It has no runtime libraries, daemon, shell scripts or dependencies on Docker, Podman, runc or other container tools.

## Build and try it

Use a normal user account with unprivileged user namespaces enabled. The build uses GNU Make, the GNU assembler and linker. Tested on Debian 13 with a Linux 6.12 kernel. The runtime uses modern Linux facilities including `close_range`, `openat2`, pidfds and namespace joining via `setns`. Some hosts, nested containers and security profiles restrict these calls. Rivet reports a Linux errno if setup fails.

```sh
make clean
make check
./rivet build -t hello tests
./rivet run --rm hello
```

The workload prints `hello from assembly PID 1`. The test target also builds the sample guest binary. No image download or service setup is needed. The test suite uses a private temporary store and launches Rivet with an empty PATH.

Try a long-running container from the same image.

```sh
./rivet run -d --name demo hello /probe sleep
./rivet ps
./rivet exec demo /probe exec
./rivet inspect demo
./rivet pause demo
./rivet unpause demo
./rivet kill demo
./rivet wait demo
./rivet rm demo
```

The sample exec command intentionally returns 17. Wait prints 137 after a kill. The sample image contains only the assembly probe. To use a shell, import a Linux root filesystem containing the shell and its runtime dependencies.

## Local images

```sh
./rivet import ./rootfs local /bin/sh
./rivet run --rm -e MESSAGE=hello local /bin/sh -c 'echo "$MESSAGE"'
./rivet save local > root.tar
./rivet load restored /bin/sh < root.tar
./rivet images
```

Import copies a directory. A local image consists of a filesystem tree and a default argument vector. Names use letters, numbers, hyphens, underscores, periods and colons. They cannot start with a period. Image names do not resolve through registries. The default store is `$HOME/.rivet`. Override it with an absolute `RIVET_HOME` path whose parent exists. Use a separate, private store outside the import tree.

The scratch builder accepts exactly this line-oriented Dockerfile subset, with a final newline and an optional last line.

```dockerfile
FROM scratch
COPY rootfs /
CMD /probe
```

COPY takes a single direct child directory of the build context. CMD splits arguments on spaces with no shell or quoting. Use `import` to supply an exact argument vector. Without a command, Rivet tries `/bin/sh`.

Save and export write uncompressed filesystem tar streams. Load accepts basic tar archives containing regular files, directories and symlinks with short paths and parent directories first. The archive omits the image command, ownership, extended attributes and layer metadata. Docker image archives, OCI layouts, compression, PAX headers, hard links and device entries are unsupported.

## Commands

| Area | Commands and behavior |
| --- | --- |
| Images | `images`, `build -t`, `import`, `load`, `save`, `tag`, `commit`, `rmi`. Tags and snapshots are full copies. |
| Containers | `create`, `run`, `start [-a]`, `restart`, `stop`, `kill`, `pause`, `unpause`, `wait`, `rename`, `rm [-f]`. Start defaults to detached. |
| Processes | `ps [-aq]`, `inspect`, `exec`, `logs [-f]`. Detached output combines stdout and stderr. Foreground processes inherit the terminal. |
| Files | `export NAME`, `cp HOST NAME:/file` and the reverse. Copy creates a new regular file. Export, copy and commit operate on the stored tree, excluding mounted data. |
| Storage | `volume create NAME`, `volume ls`, `volume rm NAME`. Mount a pre-existing volume with `-v NAME:/data` or an absolute host directory with `-v /host/path:/data:ro`. Targets are single top-level directories. |

Run and create accept `--name`, `-d`, `--rm`, `--read-only`, `-w`, repeated `-e KEY=VALUE`, `-v` and `--network none|host`. Put flags before the image. The default network is isolated. Host mode shares the host network. The engine does not provide bridge networking, published ports or registry pull/push.

## Runtime and limits

Each launch creates a supervisor, a namespace setup process and the workload. The supervisor holds a directory lock while the container runs. The runtime maps the current user to guest UID 0, creates mount, PID, IPC, UTS and normally network namespaces, mounts procfs and a minimal dev tree, pivots to the private root, clears capabilities and sets no-new-privileges. The workload is PID 1. Stop sends SIGTERM, waits up to five seconds and escalates to SIGKILL. Pause and unpause signal PID 1 only. A paused container still appears active in ps.

Use trusted workloads and local filesystem inputs. This experimental runtime has no seccomp policy, cgroup resource limits, multi-user mappings, production isolation audit, terminal allocation or automatic restart policy. Workloads must handle PID 1 signal and reaping duties. Snapshots of running containers can race with writes. A crash can leave partial state or a hidden staging directory. Use a disposable store for experiments.

## Verification

`make check` builds and runs the assembly driver in `tests/check.s`. It exercises a scratch build, PID and capability checks, descriptor closure, volume persistence and read-only enforcement, create/rename/copy, attached and detached execution, exec status, pause/resume, kill/wait, logs, commit, cleanup and a save/load round trip. To inspect linkage, run `readelf -d rivet` and `nm -u rivet`. The first reports no dynamic section and the second has no output.
