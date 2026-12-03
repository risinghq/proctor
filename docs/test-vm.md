# Test VMs

[vm.sh](../tools/windows-vm/vm.sh) makes disposable Windows 11 Home or Pro VMs
on a Linux host. Nothing needs a click: Windows installs from
[autounattend.xml](../tools/windows-vm/autounattend.xml), signs in an
administrator, and accepts SSH.

The host needs Docker, `/dev/kvm`, `curl`, `ssh`, about 6 GB of free memory per
running VM and 40 GB of disk. Run it as a user in the `docker` group.

## Run the round trip

```bash
./tools/windows-vm/vm.sh test home
```

This starts a fresh VM, copies the checkout into it, runs
[RoundTrip.ps1](../tests/RoundTrip.ps1) in the signed-in desktop session, and
deletes the VM. A failed run keeps the VM and prints its name. The log is kept
either way.

## Use a VM

```bash
./tools/windows-vm/vm.sh up lab home
./tools/windows-vm/vm.sh ssh lab 'Get-CimInstance Win32_OperatingSystem'
./tools/windows-vm/vm.sh ssh lab        # interactive PowerShell
./tools/windows-vm/vm.sh ls             # state and forwarded ports
./tools/windows-vm/vm.sh rm lab
```

The port mapped to `8006` in `ls` serves the VM's screen in a browser. Both
ports listen on the host's loopback only; use `ssh -L` to reach them from
another machine.

## Base images

The first `up` or `test` of an edition builds its base image: it downloads
Windows from Microsoft and installs it. `vm.sh build home` does only that step.
Later VMs are copy-on-write clones of the base.

To rebuild a base, remove that edition's VMs, delete its directory under
`~/.local/share/proctor-vm/base/` (`sudo` is needed; the container writes as
root), and build again. Rebuild after changing `autounattend.xml` or
[setup.ps1](../tools/windows-vm/guest/setup.ps1).

| Variable | Default | Meaning |
|---|---|---|
| `PROCTOR_VM_HOME` | `~/.local/share/proctor-vm` | base images, VMs and logs |
| `PROCTOR_VM_RAM` | `6G` | memory per VM |
| `PROCTOR_VM_CPUS` | `4` | cores per VM |

## What differs from a school laptop

- Windows is not activated. The answer file holds Microsoft's public generic
  keys, which only select the edition.
- Automatic updates, sleep and screen blanking are off.
- OpenSSH is installed, and the administrator signs in automatically.
- A passing round trip does not show that the kiosk starts after a reboot.
  Check that on the VM's screen.

The container is [dockur/windows](https://github.com/dockur/windows), pinned by
digest in `vm.sh`.
