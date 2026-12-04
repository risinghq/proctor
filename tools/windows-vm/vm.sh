#!/usr/bin/env bash
# Disposable Windows 11 VMs on a Linux host with KVM and Docker.
# docs/test-vm.md is the manual.
set -euo pipefail

IMAGE=dockurr/windows@sha256:16fd7c39a3e48bb946d29c59dc6015942e5b900a1fa5d7e5552053bfc48ee2ea # 6.06
SSH_MSI_URL=https://github.com/PowerShell/Win32-OpenSSH/releases/download/10.0.0.0p2-Preview/OpenSSH-Win64-v10.0.0.0.msi
SSH_MSI_SHA256=ddec9c53864280759cf9f74791cefd387100e3946aa849a1c138a4ed1b96b7d9
GUEST_USER=Tester
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
STATE=${PROCTOR_VM_HOME:-$HOME/.local/share/proctor-vm}
RAM=${PROCTOR_VM_RAM:-6G}
CPUS=${PROCTOR_VM_CPUS:-4}

usage() {
	cat >&2 <<USAGE
usage: vm.sh build home|pro          install the base image (once per edition)
       vm.sh up NAME home|pro        start a fresh VM cloned from the base
       vm.sh ssh NAME [COMMAND...]   open or run PowerShell in the VM
       vm.sh rm NAME                 delete the VM and its disk
       vm.sh ls                      list VMs
       vm.sh test home|pro           round trip and boot check in a fresh VM, then delete it
USAGE
	exit 2
}

die() {
	echo "vm.sh: $*" >&2
	exit 1
}

check_host() {
	[ -w /dev/kvm ] || die "this host has no usable /dev/kvm"
	docker info >/dev/null 2>&1 || die "docker is not available to this user"
}

check_name() {
	[[ $1 =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "VM names use a-z, 0-9 and '-': $1"
}

# The container writes its files as root.
as_root() {
	local dir=$1
	shift
	docker run --rm -v "$dir:/work" -w /work --entrypoint "$1" "$IMAGE" "${@:2}"
}

remove_dir() {
	[ -d "$1" ] || return 0
	as_root "$(dirname "$1")" rm -rf -- "/work/$(basename "$1")"
}

edition_settings() {
	case $1 in
	home) IMAGE_NAME='Windows 11 Home' PRODUCT_KEY=YTMG3-N6DKC-DKB77-7M9GH-8HVX7 ;;
	pro) IMAGE_NAME='Windows 11 Pro' PRODUCT_KEY=VK7JG-NPHTM-C97JM-9MPGT-3V66T ;;
	*) die "edition must be home or pro: $1" ;;
	esac
}

# start_container NAME DIR EDITION [docker run options...]
start_container() {
	local name=$1 dir=$2 edition=$3
	shift 3
	docker run -d --name "proctor-vm-$name" \
		--label proctor-vm="$name" --label proctor-vm.dir="$dir" --label proctor-vm.edition="$edition" \
		--device /dev/kvm --device /dev/net/tun --cap-add NET_ADMIN --stop-timeout 120 \
		-e VERSION=11 -e EDITION="$edition" -e BOOT_MODE=windows_secure \
		-e RAM_SIZE="$RAM" -e CPU_CORES="$CPUS" -e DISK_SIZE=64G -e DISK_FMT=qcow2 \
		-p 127.0.0.1::22 -p 127.0.0.1::8006 \
		-v "$dir/storage:/storage" "$@" "$IMAGE" >/dev/null
}

# ssh_options NAME DIR: how ssh and scp reach the VM.
ssh_options() {
	local address
	address=$(docker port "proctor-vm-$1" 22/tcp) || return 1
	SSH_OPTIONS=(-i "$2/id_ed25519" -o "Port=${address##*:}"
		-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR
		-o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=15)
}

# guest NAME DIR [COMMAND...]: the command is meant for the guest shell.
# shellcheck disable=SC2029
guest() {
	local name=$1 dir=$2
	shift 2
	ssh_options "$name" "$dir" || return 1
	ssh "${SSH_OPTIONS[@]}" "$GUEST_USER@127.0.0.1" "$@"
}

# Ready means setup finished and the user's desktop is up.
wait_ready() {
	local name=$1 dir=$2 minutes=$3 deadline
	deadline=$((SECONDS + minutes * 60))
	echo "waiting for Windows (up to $minutes min); screen: http://$(docker port "proctor-vm-$name" 8006/tcp)" >&2
	until guest "$name" "$dir" "if ((Test-Path C:\\proctor-vm\\ready) -and (Get-Process explorer -ErrorAction SilentlyContinue)) { exit 0 }; exit 1" </dev/null >/dev/null 2>&1; do
		[ "$(docker inspect -f '{{.State.Running}}' "proctor-vm-$name")" = true ] ||
			die "the VM stopped; see: docker logs proctor-vm-$name"
		[ "$SECONDS" -lt "$deadline" ] ||
			die "Windows was not ready in $minutes min; see: docker logs proctor-vm-$name"
		sleep 10
	done
}

cmd_build() {
	local edition=$1 dir=$STATE/base/$1 password
	edition_settings "$edition"
	[ ! -e "$dir/complete" ] || die "base $edition exists; delete $dir to rebuild it"
	docker rm -f "proctor-vm-base-$edition" >/dev/null 2>&1 || true
	[ -z "$(docker ps -aq --filter label=proctor-vm.edition="$edition")" ] ||
		die "remove the $edition VMs first (vm.sh ls)"
	remove_dir "$dir"
	mkdir -p "$dir/storage" "$dir/oem" "$STATE/cache"

	local msi=$STATE/cache/${SSH_MSI_URL##*/}
	[ -f "$msi" ] || curl -fsSL -o "$msi" "$SSH_MSI_URL"
	echo "$SSH_MSI_SHA256  $msi" | sha256sum -c --quiet
	cp "$msi" "$dir/oem/openssh.msi"
	cp "$HERE/guest/setup.ps1" "$dir/oem/setup.ps1"
	ssh-keygen -q -t ed25519 -N '' -f "$dir/id_ed25519"
	cp "$dir/id_ed25519.pub" "$dir/oem/authorized_key"
	password="Pv1-$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')"
	(umask 077 && echo "$password" >"$dir/password")
	sed -e "s/@@IMAGE_NAME@@/$IMAGE_NAME/" -e "s/@@PRODUCT_KEY@@/$PRODUCT_KEY/" \
		-e "s/@@USER@@/$GUEST_USER/g" -e "s/@@PASSWORD@@/$password/g" \
		"$HERE/autounattend.xml" >"$dir/autounattend.xml"

	start_container "base-$edition" "$dir" "$edition" \
		-v "$dir/autounattend.xml:/custom.xml:ro" -v "$dir/oem:/oem:ro"
	wait_ready "base-$edition" "$dir" 90
	guest "base-$edition" "$dir" 'shutdown.exe /s /t 5' </dev/null
	timeout 600 docker wait "proctor-vm-base-$edition" >/dev/null ||
		die "the base VM did not shut down"
	docker rm "proctor-vm-base-$edition" >/dev/null
	touch "$dir/complete"
	echo "base $edition is ready"
}

cmd_up() {
	local name=$1 edition=$2 dir=$STATE/vm/$1 base=$STATE/base/$2
	check_name "$name"
	edition_settings "$edition"
	[ -e "$base/complete" ] || cmd_build "$edition"
	[ ! -e "$dir" ] || die "VM $name exists; delete it with: vm.sh rm $name"
	mkdir -p "$dir/storage"
	cp "$base/id_ed25519" "$dir/id_ed25519"
	# The disk is a copy-on-write layer over the base; the other files are the
	# machine's firmware and identity.
	docker run --rm -v "$base/storage:/base:ro" -v "$dir/storage:/storage" --entrypoint bash "$IMAGE" -ec '
		shopt -s dotglob nullglob
		for file in /base/*; do
			case $file in
			*.qcow2 | *.iso) ;;
			*) cp -a "$file" /storage/ ;;
			esac
		done
		qemu-img create -q -f qcow2 -b /base/data.qcow2 -F qcow2 /storage/data.qcow2'
	start_container "$name" "$dir" "$edition" -v "$base/storage:/base:ro"
	wait_ready "$name" "$dir" 10
	echo "VM $name is ready"
}

cmd_ssh() {
	local name=$1
	shift
	check_name "$name"
	[ -d "$STATE/vm/$name" ] || die "no VM named $name"
	guest "$name" "$STATE/vm/$name" "$@"
}

cmd_rm() {
	check_name "$1"
	docker rm -f "proctor-vm-$1" >/dev/null 2>&1 || true
	remove_dir "$STATE/vm/$1"
}

cmd_ls() {
	docker ps -a --filter label=proctor-vm \
		--format 'table {{.Label "proctor-vm"}}\t{{.Label "proctor-vm.edition"}}\t{{.Status}}\t{{.Ports}}'
}

# guest_script NAME DIR SCRIPT: run a script from tools/windows-vm/guest.
guest_script() {
	guest "$1" "$2" "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\proctor-vm\\checkout\\tools\\windows-vm\\guest\\$3; exit \$LASTEXITCODE" </dev/null
}

# reboot_guest NAME DIR: restart Windows and wait until SSH answers from the new
# boot. The installed auto-logon decides who gets the desktop.
reboot_guest() {
	local boot='(Get-CimInstance Win32_OperatingSystem).LastBootUpTime.Ticks' before after deadline
	before=$(guest "$1" "$2" "$boot" </dev/null) || return 1
	guest "$1" "$2" 'shutdown.exe /r /t 2' </dev/null || return 1
	deadline=$((SECONDS + 600))
	while [ "$SECONDS" -lt "$deadline" ]; do
		sleep 10
		after=$(guest "$1" "$2" "$boot" </dev/null 2>/dev/null) && [ "$after" != "$before" ] && return 0
	done
	echo "vm.sh: Windows did not come back from the reboot" >&2
	return 1
}

# boot_check NAME DIR: install, reboot, and look for the running kiosk.
boot_check() {
	guest_script "$1" "$2" Install-BootCheck.ps1 &&
		reboot_guest "$1" "$2" &&
		guest_script "$1" "$2" Test-Boot.ps1
}

# The single-quoted commands are PowerShell; the guest expands them.
# shellcheck disable=SC2016
cmd_test() {
	local edition=$1 name results status=0
	name=test-$edition-$$
	results=$STATE/results/$(date -u +%Y%m%dT%H%M%SZ)-$edition
	cmd_up "$name" "$edition"
	mkdir -p "$results"
	local dir=$STATE/vm/$name
	tar -C "$ROOT" -cf "$results/checkout.tar" apps packages tests tools/windows-vm/guest
	ssh_options "$name" "$dir"
	scp -q "${SSH_OPTIONS[@]}" "$results/checkout.tar" "$GUEST_USER@127.0.0.1:checkout.tar"
	rm "$results/checkout.tar"
	guest "$name" "$dir" 'New-Item -ItemType Directory C:\proctor-vm\checkout | Out-Null; tar.exe -xf $HOME\checkout.tar -C C:\proctor-vm\checkout; exit $LASTEXITCODE' </dev/null
	guest_script "$name" "$dir" 'Invoke-RoundTrip.ps1 -TimeoutMinutes 30' |
		tee "$results/roundtrip.log" || status=$?
	if [ "$status" -ne 0 ]; then
		echo "round trip failed ($status). VM $name is kept for diagnosis. Log: $results/roundtrip.log" >&2
		return "$status"
	fi
	boot_check "$name" "$dir" 2>&1 | tee "$results/boot.log" || status=$?
	if [ "$status" -ne 0 ]; then
		echo "boot check failed ($status). VM $name is kept for diagnosis. Log: $results/boot.log" >&2
		return "$status"
	fi
	cmd_rm "$name"
	echo "round trip and boot check passed. Logs: $results"
}

[ $# -ge 1 ] || usage
command=$1
shift
case "$command:$#" in
build:1 | up:2 | rm:1 | ls:0 | test:1) check_host && "cmd_$command" "$@" ;;
ssh:0) usage ;;
ssh:*) check_host && cmd_ssh "$@" ;;
*) usage ;;
esac
