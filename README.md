# Rivet

A rootless Linux container engine written entirely in x86-64 assembly. One 48 KB static binary with no libc, no daemon and no container runtime underneath: it talks straight to the kernel.

```console
$ make alpine
$ ./rivet run --rm -it alpine
/ # cat /etc/alpine-release
3.25.1
```

It runs real distributions, including `apk` and `apt`, with interactive terminals, volumes, `exec`, snapshots and image import/export.

> **Experimental.** Use it with workloads you trust. There is no seccomp filter, no resource limits and no security audit. See [Limits](#limits).

## Benchmarks

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="bench/chart-dark.svg">
  <img alt="Median latency, Rivet against Podman. Run Alpine: 31 against 588 ms. Run Debian slim: 32 against 595 ms. Exec: 3.5 against 311 ms." src="bench/chart-light.svg">
</picture>

| Median | Rivet | Podman | |
| --- | ---: | ---: | --- |
| `run --rm` Alpine | **31 ms** | 588 ms | 19× faster |
| `run --rm` Debian slim | **32 ms** | 595 ms | 18× faster |
| `exec` in a running container | **3.5 ms** | 311 ms | 89× faster |
| Load Alpine (3.7 MB gzip) | **0.33 s** | 0.99 s | 3.0× faster |
| Load Debian slim (30 MB gzip) | **2.8 s** | 6.3 s | 2.3× faster |
| Monitor memory per idle container | **84 KiB** | 607 KiB | 7.2× smaller |

Containers share their image through overlayfs, so start time doesn't depend on image size and a new container takes almost no disk space.

**Podman does more per launch,** including cgroups and seccomp. This measures what each command costs you, not equivalent work.

Measured on a Xeon E5-2680 v3 with ext4 and Linux 6.12, against rootless Podman 5.4.2 with runc and overlay. Both engines used the same root filesystems with networking off, in alternating order: 15 Alpine runs, 10 Debian runs, 20 execs and 3 loads. The machine was in light use. Memory is the proportional set size of the processes each engine keeps running. Raw data is in [`bench/results.json`](bench/results.json). To reproduce it, save the two root filesystems that the Makefile downloads, then run:

```sh
python3 bench/bench.py alpine.tar.gz debian.tar.gz /var/tmp/rivet-bench > bench/results.json
python3 bench/chart.py
```

## Get started

You need x86-64 Linux with unprivileged user namespaces, GNU Make and binutils. The `make alpine` and `make debian` targets also use curl. Rivet is tested on Debian 13 with Linux 6.12.

```sh
git clone https://github.com/umyeshihello/rivet
cd rivet
make alpine debian      # build, then download and load the official images
./rivet run --rm -it debian
```

Also install the `uidmap` package and check that your user has a range in `/etc/subuid` and `/etc/subgid`, which is the default on Debian and Ubuntu. The kernel only lets a privileged helper map more than one user ID, so this is the one outside program Rivet calls. Without it, containers have only a root user, and `apt` needs `-o APT::Sandbox::User=root`.

### Install packages and save the result

```sh
./rivet run --name setup --network host debian sh -c 'apt-get update && apt-get install -y python3'
./rivet commit setup debian-python
./rivet run --rm debian-python python3 -c 'print(6 * 7)'
```

Containers have only loopback networking unless you pass `--network host`.

### Run something in the background

```sh
./rivet run -dit --name box alpine
./rivet exec -it box sh
./rivet stop box
./rivet rm box
```

### Share files

```sh
./rivet volume create data
./rivet run --rm -v data:/data -v "$PWD:/src:ro" alpine ls /src
```

### Bring your own image

```sh
docker export CONTAINER | ./rivet load myimage /bin/sh
```

## Commands

| | |
| --- | --- |
| Images | `images` `load` `save` `import` `build` `tag` `commit` `rmi` |
| Containers | `run` `create` `start` `restart` `stop` `kill` `pause` `unpause` `wait` `rename` `rm` |
| Inside | `exec` `logs` `cp` `export` `inspect` `ps` |
| Storage | `volume create` `volume ls` `volume rm` |

Options for `run` and `create` go before the image name:

| Option | Effect |
| --- | --- |
| `-it` | Interactive terminal |
| `-d` | Run in the background |
| `--rm` | Remove the container when it exits |
| `--name NAME` | Name it; also sets the hostname |
| `-e KEY=VALUE` | Set an environment variable |
| `-w DIR` | Working directory, created if missing |
| `-v SOURCE:/path[:ro]` | Mount an existing volume, or an absolute host path |
| `--network none\|host` | Isolated (default), or share the host's network |
| `--read-only` | Read-only root filesystem |

`./rivet --help` lists the full syntax. Data lives in `~/.rivet`; set `RIVET_HOME` to an absolute path to move it.

## Limits

**Not implemented:** registry pull and push, bridge networking and published ports, resource limits, seccomp, restart policies, and multi-layer images.

**Images** are flat root filesystems in tar or tar.gz form, not `docker save` or OCI archives. Ownership, modes and modification times are kept. Extended attributes, including file capabilities, are dropped, device nodes are skipped, and hard links become separate copies. `import` makes root the owner of everything.

**Disk use:** containers store only their changes, but `commit` and `tag` make full copies. An image can't be removed while a container uses it. On filesystems where unprivileged overlayfs isn't available, Rivet copies the whole image for each container instead, which is slower.

**Builds** support only this three-line Dockerfile, where `COPY` names one directory and `CMD` splits on spaces:

```dockerfile
FROM scratch
COPY rootfs /
CMD /probe
```

**Behavior to expect:** `sudo` can't elevate a non-root user inside a container. `pause` stops only the main process. `commit` on a running container can catch files mid-write.

## How it works

Each container has a supervisor, which holds its lock and records its exit status, and a second process that sets up the namespaces and relays the terminal. Your user becomes root inside a user namespace, and your subordinate ID range supplies the other users. The workload runs as PID 1 in its own mount, PID, IPC, UTS and network namespaces, with Docker's default capabilities confined to that user namespace.

| Source | Responsibility |
| --- | --- |
| `abi.s` `util.s` | Syscall and control-flow macros, shared helpers |
| `main.s` `container.s` | Command line, options, container lifecycle |
| `runtime.s` `userns.s` `terminal.s` | Namespaces and mounts, ID mapping, pseudo-terminals |
| `storage.s` `layer.s` `tree.s` `copy.s` | Images, overlay layers, containers and volumes on disk |
| `archive.s` `inflate.s` `build.s` | Tar, gzip decompression, Dockerfile subset |

The engine, its test driver and the test workload are about 2,600 lines of GNU assembly in Intel syntax. Only the benchmark scripts are Python.

## Tests

```sh
make check
```

This runs the engine in a private temporary store with an empty `PATH`. It covers builds, isolation, volumes, the container lifecycle, `exec` exit codes, logs, snapshots, and tar and gzip round trips.
