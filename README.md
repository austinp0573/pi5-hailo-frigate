# raspberry pi 5 hailo ai hat system setup

from-scratch setup runbook for a raspberry pi 5 with the 26 TOPS hailo-8 AI HAT+ and camera module 3 wide, running frigate on containerd and nerdctl for the pi camera and 3 additional cameras.

high-level provisioning order:

1. install raspberry pi OS and apply base host setup (packages, shell, wi-fi, htop, vim)
2. configure debian backports, `/boot/firmware/config.txt`, cgroups in `/boot/firmware/cmdline.txt`, IPv4 forwarding, and bootloader firmware, then reboot
3. install pinned hailo 4.23.0 packages, hold them, archive the `.deb` files, apply the DKMS `find_vma` patch, and reboot
4. install containerd, CNI plugins, nerdctl, and buildkit
5. build the custom frigate image with hailort 4.23.0 and start compose
6. configure camera module 3 wide, mediamtx, and frigate cameras

```bash
.
├── build
│   └── Dockerfile
├── compose.yml
├── config
│   └── config.yml
├── LICENSE
├── mediamtx.yml
├── patches
│   └── vdma-mmap-lock.patch
├── README.md
└── scripts
    ├── install-buildkit.sh
    ├── install-cni-plugins.sh
    └── install-nerdctl.sh
```

## initial host setup

### flash raspberry pi OS lite to microSD card

### base packages

```bash
sudo apt-get update && sudo apt-get full-upgrade -y
sudo apt-get install -y vim-nox fastfetch bat tree lm-sensors iptables
sudo apt-get purge -y nano
```

### shell prompt

create `~/install-prompt.sh` and run it as `sudo`:

```bash
cat > ~/install-prompt.sh << 'SCRIPT_EOF'
#!/usr/bin/env bash
set -euo pipefail

MODE="server"

usage() {
    cat <<'EOF'
Usage: sudo ./install-prompt.sh [--server | --local]

Installs /etc/custom-prompt.sh and wires it into /etc/skel/.bashrc,
/root/.bashrc, and /home/*/.bashrc (idempotent).

Options:
  --server   Mark this machine as a server (default; always shows the = prefix)
  --local    Mark this machine as a personal device (= prefix only over SSH)
  -h, --help Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --server) MODE="server" ;;
        --local)  MODE="local" ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
    shift
done

if [ "$EUID" -ne 0 ]; then
    echo "Run as root (e.g., sudo $0)." >&2
    exit 1
fi

if [ "$MODE" = "server" ]; then
    touch /etc/prompt-server
    chmod 0644 /etc/prompt-server
else
    rm -f /etc/prompt-server
fi

cat <<'EOF' > /etc/custom-prompt.sh
[[ $- == *i* ]] || return

if [ -n "${SSH_CONNECTION:-}" ] || [ -f /etc/prompt-server ]; then
    _p_bar='\[\e[38;2;255;180;0m\]=\[\e[0m\]'
else
    _p_bar=''
fi

if [ "$EUID" -eq 0 ]; then
    _p_uh='\[\e[38;2;255;0;0m\]'
else
    _p_uh='\[\e[38;2;0;255;0m\]'
fi

PS1="${_p_bar}"'${debian_chroot:+($debian_chroot)}'"${_p_uh}"'\[\e[1m\]\u\[\e[0m\]\[\e[38;2;0;129;255m\]\[\e[1m\]'"${_p_uh}"'\h\[\e[0m\]\[\e[38;2;125;125;125m\](\[\e[1m\]\[\e[38;2;0;129;255m\]\j\[\e[0m\]\[\e[38;2;125;125;125m\]):\[\e[1m\]\[\e[38;2;110;90;255m\]\w\[\e[0m\]\n'"${_p_bar}"'\[\e[38;2;125;125;125m\][\[\e[0m\]\[\e[38;2;255;0;0m\]$?\[\e[0m\]\[\e[38;2;125;125;125m\]]\[\e[0m\] \[\e[38;2;0;129;255m\]\[\e[1m\]\$\[\e[0m\] '
unset _p_bar _p_uh
EOF
chmod 0644 /etc/custom-prompt.sh

HOOK='[ -r /etc/custom-prompt.sh ] && source /etc/custom-prompt.sh'
for rc in /etc/skel/.bashrc /root/.bashrc /home/*/.bashrc; do
    [ -f "$rc" ] || continue
    grep -Fqx "$HOOK" "$rc" || printf '\n%s\n' "$HOOK" >> "$rc"
done
SCRIPT_EOF
chmod +x ~/install-prompt.sh
sudo ~/install-prompt.sh
```

### wi-fi power saving

if connecting via wi-fi, disable power saving to avoid connection drops.

check current state:

```bash
iw dev wlan0 get power_save
```

if it returns `Power save: on`, disable it now and persist it in NetworkManager:

```bash
sudo iw dev wlan0 set power_save off
sudo nmcli connection modify <WIFI-CONNECTION-NAME (for example netplan-wlan0-Cool_WIFI)> 802-11-wireless.powersave 2
```

### shell aliases

```bash
cat << 'EOF' | sudo tee /etc/profile.d/10-aliases.sh
export BAT_PAGING=never
alias free='free -h'
alias l='ls -Alrth'
alias bat=batcat
alias tree='tree -Caqht --du'
EOF
```

### welcome banner and motd

```bash
cat << 'EOF' | sudo tee /etc/profile.d/30-welcome.sh
# only for interactive shells
case $- in
    *i*) ;;
    *) return ;;
esac
clear
echo ""
command -v fastfetch >/dev/null 2>&1 && fastfetch
echo ""
echo "welcome to $HOSTNAME $(whoami) - DATE: $(date +'%A %F%r')"
if [ -s /etc/motd ]; then
    echo ""
    cat /etc/motd
fi
echo ""
EOF
```

```bash
sudo tee /etc/motd << 'EOF'

<YOUR MESSAGE, OR OBVIOUSLY JUST LEAVE IT BLANK AND DON'T RUN THIS, THOUGH IF YOU DO THAT, AND KEEP THE WELCOME, YOU'LL WANT TO printf "" | sudo tee /etc/motd>
EOF
```

### htop config

```bash
mkdir -p ~/.config/htop
cat << 'EOF' | tee ~/.config/htop/htoprc
# Beware! This file is rewritten by htop when settings are changed in the interface.
# The parser is also very primitive, and not human-friendly.
htop_version=3.4.1
config_reader_min_version=3
fields=0 48 17 18 38 39 40 2 46 47 49 1
hide_kernel_threads=1
hide_userland_threads=0
hide_running_in_container=0
shadow_other_users=0
show_thread_names=0
show_program_path=1
highlight_base_name=0
highlight_deleted_exe=1
shadow_distribution_path_prefix=0
highlight_megabytes=1
highlight_threads=1
highlight_changes=0
highlight_changes_delay_secs=5
find_comm_in_cmdline=1
strip_exe_from_cmdline=1
show_merged_command=0
header_margin=1
screen_tabs=1
detailed_cpu_time=0
cpu_count_from_one=0
show_cpu_usage=1
show_cpu_frequency=1
show_cpu_temperature=1
degree_fahrenheit=0
show_cached_memory=1
update_process_names=0
account_guest_in_cpu_meter=0
color_scheme=5
enable_mouse=1
delay=15
hide_function_bar=0
header_layout=two_50_50
column_meters_0=AllCPUs2 CPU Memory Memory Swap Systemd
column_meter_modes_0=1 1 1 2 1 2
column_meters_1=Hostname System DateTime Uptime Tasks LoadAverage DiskIO NetworkIO
column_meter_modes_1=2 2 2 2 2 2 2 2
tree_view=0
sort_key=46
tree_sort_key=0
sort_direction=-1
tree_sort_direction=1
tree_view_always_by_pid=0
all_branches_collapsed=0
screen:Main=PID USER PRIORITY NICE M_VIRT M_RESIDENT M_SHARE STATE PERCENT_CPU PERCENT_MEM TIME Command
.sort_key=PERCENT_CPU
.tree_sort_key=PID
.tree_view_always_by_pid=0
.tree_view=0
.sort_direction=-1
.tree_sort_direction=1
.all_branches_collapsed=0
screen:I/O=PID USER IO_PRIORITY IO_RATE IO_READ_RATE IO_WRITE_RATE PERCENT_SWAP_DELAY PERCENT_IO_DELAY Command
.sort_key=IO_RATE
.tree_sort_key=PID
.tree_view_always_by_pid=0
.tree_view=0
.sort_direction=-1
.tree_sort_direction=1
.all_branches_collapsed=0
EOF
sudo mkdir -p /root/.config/htop
sudo cp ~/.config/htop/htoprc /root/.config/htop/
```

### vim config

```bash
cat << 'EOF' | tee ~/.vimrc
" ============================================================
" .vimrc — quality of life config for note-taking
" Place at: ~/.vimrc
" ============================================================

set nocompatible          " drop vi compatibility
filetype plugin indent on " filetype detection
syntax on                 " syntax highlighting

set encoding=utf-8
set fileencoding=utf-8

" fix vim saving into a new inode issue with compose mounts
" set backupcopy=yes

" F5 toggles visibility for non-visible chars
set listchars=tab:>-,space:.,trail:~,eol:$,nbsp:+
nnoremap <F5> :set list!<CR>

" ------------------------------------------------------------
" Appearance
" ------------------------------------------------------------
set number                " line numbers
" set relativenumber        " relative line numbers (great for jumping)
set cursorline            " highlight current line
set scrolloff=8           " keep 8 lines visible above/below cursor
set wrap                  " wrap long lines
set linebreak             " wrap at word boundaries, not mid-word
" set colorcolumn=80        " subtle column guide


" ------------------------------------------------------------
" Behaviour
" ------------------------------------------------------------
set hidden                " switch buffers without saving
set autoread              " reload files changed outside vim
set backspace=indent,eol,start  " sensible backspace

set incsearch             " search as you type
set hlsearch              " highlight search matches
set ignorecase            " case-insensitive search...
set smartcase             " ...unless you type a capital

set wildmenu              " tab-complete in command mode
set wildmode=list:longest

" Clear search highlight with Escape
nnoremap <Esc> :nohlsearch<CR>


" ------------------------------------------------------------
" Indentation
" ------------------------------------------------------------
set tabstop=2
set shiftwidth=2
set expandtab             " spaces instead of tabs
set autoindent
set smartindent


" ------------------------------------------------------------
" Undo & backup
" ------------------------------------------------------------
set undofile              " persistent undo across sessions
set undodir=~/.vim/undo   " store undo files here (create dir if needed)
set noswapfile            " no swap files — git handles backup
set nobackup


" ------------------------------------------------------------
" Markdown-specific
" ------------------------------------------------------------
"augroup markdown
"  autocmd!
"  autocmd FileType markdown setlocal spell        " spellcheck in .md files
"  autocmd FileType markdown setlocal spelllang=en_us
"  autocmd FileType markdown setlocal conceallevel=2  " cleaner look
"  autocmd FileType markdown setlocal textwidth=80
"augroup END


" ------------------------------------------------------------
" Quality of life mappings
" ------------------------------------------------------------

" Insert today's date with leader+d
nnoremap <leader>d :r !date +\%A:\%Y-\%m-\%d<CR>

" Navigate wrapped lines naturally
nnoremap j gj
nnoremap k gk

" Insert the current time using <leader>t
nnoremap <leader>t i<C-R>=strftime("%I:%M:%S-%p")<CR>
EOF
mkdir -p ~/.vim/undo
```

## debian backports

### verify architecture and release

```bash
dpkg --print-architecture
grep -E '^(VERSION_CODENAME|PRETTY_NAME)=' /etc/os-release
ls -l /usr/share/keyrings/debian-archive-keyring.gpg
```

### add backports in deb822 format

```bash
sudo tee /etc/apt/sources.list.d/debian-backports.sources > /dev/null <<'EOF'
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie-backports
Components: main contrib non-free non-free-firmware
Enabled: yes
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
```

```bash
sudo apt-get update
apt-cache policy | grep -A 2 trixie-backports
```

note: if it has been a long time or you are on a newer debian release, check `VERSION_CODENAME` above and update `trixie-backports` to match.

## firmware, boot config, and overclocking

reference: [raspberry pi 5 overclocking guide](https://github.com/cmd0s/Pi-Under-Pressure/blob/main/RPi5-OC-Guide.md)

### hardware revision check

this pi has the older CPU revision (`Rev 1.0`, revision `d04170`):

```bash
:~ $ cat /proc/device-tree/model; printf "\n"
Raspberry Pi 5 Model B Rev 1.0
```

```bash
:~ $ cat /proc/cpuinfo
processor	: 0
BogoMIPS	: 108.00
Features	: fp asimd evtstrm aes pmull sha1 sha2 crc32 atomics fphp asimdhp cpuid asimdrdm lrcpc dcpop asimddp
CPU implementer	: 0x41
CPU architecture: 8
CPU variant	: 0x4
CPU part	: 0xd0b
CPU revision	: 1

processor	: 1
BogoMIPS	: 108.00
Features	: fp asimd evtstrm aes pmull sha1 sha2 crc32 atomics fphp asimdhp cpuid asimdrdm lrcpc dcpop asimddp
CPU implementer	: 0x41
CPU architecture: 8
CPU variant	: 0x4
CPU part	: 0xd0b
CPU revision	: 1

processor	: 2
BogoMIPS	: 108.00
Features	: fp asimd evtstrm aes pmull sha1 sha2 crc32 atomics fphp asimdhp cpuid asimdrdm lrcpc dcpop asimddp
CPU implementer	: 0x41
CPU architecture: 8
CPU variant	: 0x4
CPU part	: 0xd0b
CPU revision	: 1

processor	: 3
BogoMIPS	: 108.00
Features	: fp asimd evtstrm aes pmull sha1 sha2 crc32 atomics fphp asimdhp cpuid asimdrdm lrcpc dcpop asimddp
CPU implementer	: 0x41
CPU architecture: 8
CPU variant	: 0x4
CPU part	: 0xd0b
CPU revision	: 1

Revision	: d04170
Serial		: SERIAL NUMBER
Model		: Raspberry Pi 5 Model B Rev 1.0
```

### edit `/boot/firmware/config.txt`

adjust `/boot/firmware/config.txt` to enable PCIe x1 gen 3 for hailo-8 bandwidth, headless GPU settings, custom fan curve, camera auto-detect, and daily-safe overclock (`2700 MHz` at `+10 mV` DVFS delta):

```bash
cat << 'EOF' | sudo tee /boot/firmware/config.txt
# For more options and information see
# http://rptl.io/configtxt
# Some settings may impact device functionality. See link above for details

# Uncomment some or all of these to enable the optional hardware interfaces
#dtparam=i2c_arm=on
#dtparam=i2s=on
#dtparam=spi=on

# disable audio subsystem
# alter if later connecting audio
dtparam=audio=off

# Additional overlays and parameters are documented
# /boot/firmware/overlays/README

# Automatically load overlays for detected cameras
camera_auto_detect=1

# Automatically load overlays for detected DSI displays
display_auto_detect=0

# Automatically load initramfs files, if found
auto_initramfs=1

# Enable DRM VC4 V3D driver
# headless gpu: disable hdmi outputs and hdmi audio while retaining v3d/drm
# comment this line out completely if no v3d/vulkan/egl offscreen workloads are needed
dtoverlay=vc4-kms-v3d,nohdmi,noaudio
max_framebuffers=2

# Don't have the firmware create an initial video= setting in cmdline.txt.
# Use the kernel's default instead.
disable_fw_kms_setup=1

# Run in 64-bit mode
arm_64bit=1

# Disable compensation for displays with overscan
disable_overscan=1

# Run as fast as firmware / board allows
arm_boost=1

# change the cooling map
dtparam=fan_temp0=36000,fan_temp0_hyst=2000,fan_temp0_speed=90
dtparam=fan_temp1=40000,fan_temp1_hyst=3000,fan_temp1_speed=150
dtparam=fan_temp2=52000,fan_temp2_hyst=4000,fan_temp2_speed=200
dtparam=fan_temp3=58000,fan_temp3_hyst=5000,fan_temp3_speed=240

[cm4]
# Enable host mode on the 2711 built-in XHCI USB controller.
# This line should be removed if the legacy DWC2 controller is required
# (e.g. for USB device mode) or if USB support is not required.
otg_mode=1

[cm5]
dtoverlay=dwc2,dr_mode=host

[pi5]
dtoverlay=nospi10

# enforce pcie x1 gen 3 (8 gt/s) for hailo-8 bandwidth
dtparam=pciex1
dtparam=pciex1_gen=3

# OVERCLOCKING
# Tell the DVFS algorithm to increase voltage by this amount (in µV; default 0).
# DVFS (Dynamic Voltage and Frequency Scaling) is a feature of the Pi 5 to increase and decrease voltage
# to parts of the SoC automatically, to conserve energy and reduce thermal load when parts of the system
# are idling. Using the _delta option allows DVFS to still work. If you just set over_voltage, you bypass DVFS entirely.
# 10000 - 25000 | +10 to +25 mV | 2600-2800 MHz | Recommended daily range with AI HAT+ stacked
# 50000 | +50 mV | 2800-3000 MHz | Upper bound of standard safe zone
over_voltage_delta=10000

# Set the Arm A76 core frequency (in MHz; default 2400)
arm_freq=2700

# Set the VideoCore VII core frequency (in MHz; default 800).
# no reason to set if headless
#gpu_freq=900

[all]
EOF
```

### enable cgroup memory in `/boot/firmware/cmdline.txt`

required so containerd and nerdctl have memory and swap limit support.

**warning: append to the existing line in `/boot/firmware/cmdline.txt`. do not overwrite what is already there, and keep the entire file on a single line.**

```txt
cgroup_memory=1 cgroup_enable=memory
```

### enable IPv4 forwarding

required for container networking (clears `WARNING: IPv4 forwarding is disabled` in `nerdctl info`).

```bash
cat << 'EOF' | sudo tee /etc/sysctl.d/99-ip-forward.conf >/dev/null
net.ipv4.ip_forward = 1
EOF
sudo sysctl --system
```

### update bootloader firmware and reboot

run `sudo raspi-config` if any interactive settings are still needed, then ensure the bootloader EEPROM is current and reboot to apply `config.txt`, `cmdline.txt`, and firmware updates together:

```bash
sudo rpi-eeprom-update -a
sudo reboot
```

### verify hailo PCIe gen 3 link

after reboot, confirm the hailo device is enumerated and negotiated at PCIe gen 3 (`8GT/s`):

```bash
lspci -nn | grep -i hailo
sudo lspci -vv | grep -A 30 -i hailo | grep -E "LnkCap:|LnkSta:"
```

## hailo stack installation, pinning, and dkms patch

### why hailo 4.23.0 is pinned and patched

the packaged `hailort-pcie-driver` `4.23.0` has a known kernel mmap locking defect that floods `journalctl` during frigate DMA buffer initialization:

```text
WARNING: CPU: 0 PID: 9990 at include/linux/rwsem.h:80 find_vma+0x6c/0x80
Comm: frigate.detecto
Tainted: G        W  O
```

references:
- upstream fix PR: [hailort-drivers PR #65](https://github.com/hailo-ai/hailort-drivers/pull/65)
- DKMS patch and override mechanism: [debian trixie dkms manual](https://manpages.debian.org/trixie/dkms/dkms.8.en.html)

this setup has two explicit version dependencies:
- the DKMS patch targets `hailo_pci` `4.23.0`
- the custom frigate image bundles `hailort` `4.23.0`

an unattended hailo upgrade can invalidate both, reintroducing kernel warnings or breaking frigate inference.

### install prerequisites and pinned hailo packages

install DKMS, patch, `fuser` (`psmisc`), and headers for the running kernel:

**NOTE**: If a new kernel is installed as part of `full-upgrade`, a reboot will be required before installing headers

```bash
sudo apt-get update
sudo apt-get -y full-upgrade
sudo apt-get install -y dkms patch psmisc
sudo apt-get install -y "linux-headers-$(uname -r)"
```

install the pinned hailo stack matching the tested `4.23.0` deployment:

```bash
sudo apt-get install -y hailo-all=5.1.1
    hailo-models=1.0.0-2 \
    hailort=4.23.0 \
    hailort-pcie-driver=4.23.0 \
    hailo-tappas-core=0:5.1.0 \
    python3-hailort=4.23.0-1 \
    python3-hailo-tappas=5.1.0 \
    rpicam-apps-hailo-postprocess=1.15.0-1
```

note: if it has been a long time since this was written, check whether PR #65 has been merged into the upstream raspberry pi hailo packages and whether frigate supports a newer hailort version before reusing these pins.

### hold the installed hailo stack

prevent automatic upgrades or removals with `apt-mark hold` (simpler than APT preference files):

```bash
sudo apt-mark hold \
    hailo-all \
    hailo-models \
    hailort \
    hailort-pcie-driver \
    hailo-tappas-core \
    python3-hailort \
    python3-hailo-tappas \
    rpicam-apps-hailo-postprocess
```

verify:

```bash
apt-mark showhold
```

### archive the `.deb` packages locally

raspberry pi's APT repository is not guaranteed to keep older package versions indefinitely. preserve the exact `.deb` files locally for reproducible rebuilds:

```bash
mkdir -p ~/frigate/packages
cd ~/frigate/packages

apt download \
    hailo-all=5.1.1 \
    hailo-models=1.0.0-2 \
    hailort=4.23.0 \
    hailort-pcie-driver=4.23.0 \
    hailo-tappas-core=5.1.0 \
    python3-hailort=4.23.0-1 \
    python3-hailo-tappas=0:5.1.0 \
    rpicam-apps-hailo-postprocess=1.15.0-1

sha256sum ./*.deb > SHA256SUMS
```

to install from the local archive later (other dependencies must still be available via APT):

```bash
cd ~/frigate/packages
sha256sum -c SHA256SUMS
sudo apt install ./*.deb
```

note: if it has been a long time, check whether these pinned versions are still the ones you want to archive.

## hailo dkms patch procedure

how it works: DKMS reads version-specific overrides from `/etc/dkms/<module>-<version>.conf` and applies patches listed in `PATCH[0]` from `/usr/src/<module>-<version>/patches/` to its temporary build tree on every kernel rebuild. the package's original `dkms.conf` and `memory.c` remain unmodified.

### 1. create the dkms patch

paste the following unified diff (backport of PR #65 adapted to `4.23.0` line numbers):

```bash
sudo install -d -m 0755 /usr/src/hailo_pci-4.23.0/patches
sudo tee /usr/src/hailo_pci-4.23.0/patches/vdma-mmap-lock.patch << 'EOF'
--- a/linux/vdma/memory.c
+++ b/linux/vdma/memory.c
@@ -169,8 +169,10 @@
     if (HAILO_DMA_DMABUF_BUFFER != buffer_type) {
+        mmap_read_lock(current->mm);
         vma = find_vma(current->mm, addr_or_fd);
         if (IS_ENABLED(HAILO_SUPPORT_MMIO_DMA_MAPPING)) {
             if (NULL == vma) {
                 dev_err(dev, "no vma for virt_addr/size = 0x%08lx/0x%08zx\n", addr_or_fd, size);
                 ret = -EFAULT;
+                mmap_read_unlock(current->mm);
                 goto cleanup;
             }
@@ -182,12 +184,14 @@
             ret = create_fd_from_vma(dev, vma);
             if (ret < 0) {
                 dev_err(dev, "Failed creating fd from vma in given dmabuf\n");
+                mmap_read_unlock(current->mm);
                 goto cleanup;
             }
             // Save original dmabuf user address in dmabuf_from_pointer_addr and override addr_or_fd with fd
             dmabuf_from_pointer_addr = addr_or_fd;
             addr_or_fd = ret;
         }
+        mmap_read_unlock(current->mm);
     }

     // TODO: is MMIO DMA MAPPINGS STILL needed after dmabuf
EOF
```

### 2. validate the patch

run a dry run before changing DKMS:

```bash
sudo patch --dry-run --forward --batch -p1 \
    -d /usr/src/hailo_pci-4.23.0 \
    -i /usr/src/hailo_pci-4.23.0/patches/vdma-mmap-lock.patch
```

both hunks must apply cleanly. stop if either fails.

### 3. configure dkms to apply the patch

create the version-specific override file (inspect it first if it already exists):

```bash
sudo vim /etc/dkms/hailo_pci-4.23.0.conf
```

```ini
PATCH[0]="vdma-mmap-lock.patch"
```

### 4. rebuild and install the driver

warning: this removes and replaces the installed hailo kernel module for the running kernel. stop all applications using `/dev/hailo0` first.

```bash
sudo fuser -v /dev/hailo0
```

confirm no processes remain on `/dev/hailo0`.

back up the existing compiled module:

```bash
sudo cp -L "$(modinfo -n hailo_pci)" \
    "/root/hailo_pci-4.23.0-$(uname -r).ko.xz"
```

remove the existing DKMS build, build with the patch, and install:

```bash
sudo dkms unbuild hailo_pci/4.23.0 -k "$(uname -r)"
sudo dkms build hailo_pci/4.23.0 -k "$(uname -r)"
```

check the build output for confirmation that DKMS applied `vdma-mmap-lock.patch` and compilation succeeded, then install:

```bash
sudo dkms install hailo_pci/4.23.0 -k "$(uname -r)"
```

verify:

```bash
dkms status
modinfo -n hailo_pci
modinfo -F version hailo_pci
```

the driver version should still report `4.23.0`. do not reboot if compilation or installation fails.

### 5. reboot and validate

reboot rather than hot-reloading the module if the running kernel has already hit the locking defect:

```bash
sudo reboot
```

confirm the loaded module matches the installed module's source version:

```bash
cat /sys/module/hailo_pci/srcversion
modinfo -F srcversion hailo_pci
```

both commands should print the exact same `srcversion`.

## rollback, maintenance, and notes

### rollback the hailo dkms patch

manual rollback:

```bash
sudo nerdctl stop frigate
sudo rm /etc/dkms/hailo_pci-4.23.0.conf
sudo rm /usr/src/hailo_pci-4.23.0/patches/vdma-mmap-lock.patch
sudo dkms unbuild hailo_pci/4.23.0 -k "$(uname -r)"
sudo dkms build hailo_pci/4.23.0 -k "$(uname -r)"
sudo dkms install hailo_pci/4.23.0 -k "$(uname -r)"
sudo reboot
```

if a rebuild fails, do not reboot. restore the backed-up `.ko.xz` module from `/root/hailo_pci-4.23.0-$(uname -r).ko.xz` (manual).

do not pin the kernel unnecessarily. the DKMS patch is designed to survive kernel upgrades, though future kernel API changes can still break compilation, so verify `dkms status` before rebooting into a new kernel.

package holds protect the running deployment. explicit versions and archived `.deb` files protect the ability to recreate it.

## container runtime (containerd, cni, nerdctl, buildkit)

### configure the docker apt repository

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

cat << 'EOF' | sudo tee /etc/apt/sources.list.d/docker.sources
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: $(. /etc/os-release && echo "$VERSION_CODENAME")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

sudo apt-get update
```

### install containerd

```bash
sudo apt-get install -y containerd.io
```

### install cni-plugins

```bash
cat > ~/install-cni-plugins.sh << 'EOF'
#!/usr/bin/env bash
set -euo pipefail

cni_version="${1:-v1.10.0}"
install_dir="${2:-/opt/cni/bin}"

if [ "$(id -u)" -ne 0 ]; then
  echo "error: run with sudo or as root when writing to ${install_dir}" >&2
  exit 1
fi

case "$(uname -m)" in
  x86_64)
    arch="amd64"
    ;;
  aarch64|arm64)
    arch="arm64"
    ;;
  *)
    echo "error: unsupported architecture $(uname -m)" >&2
    exit 1
    ;;
esac

tarball="cni-plugins-linux-${arch}-${cni_version}.tgz"
base_url="https://github.com/containernetworking/plugins/releases/download/${cni_version}"
work_dir="$(mktemp -d)"

cleanup() {
  rm -rf "${work_dir}"
}
trap cleanup EXIT

# download release archive and checksum
curl -fsSL -o "${work_dir}/${tarball}" "${base_url}/${tarball}"
curl -fsSL -o "${work_dir}/${tarball}.sha256" "${base_url}/${tarball}.sha256"

# verify integrity before extracting
cd "${work_dir}"
sha256sum -c "${tarball}.sha256"

# extract into target directory
mkdir -p "${install_dir}"
tar -C "${install_dir}" -xzf "${work_dir}/${tarball}"

# verify installed bridge plugin
"${install_dir}/bridge" 2>&1 || true
EOF
chmod +x ~/install-cni-plugins.sh
sudo ~/install-cni-plugins.sh
```

note: if it has been a long time, check upstream `containernetworking/plugins` releases and update `cni_version` (`v1.10.0`) or pass a newer version as `$1`.

### install nerdctl

```bash
cat > ~/install-nerdctl.sh << 'EOF'
#!/usr/bin/env bash

VERSION="${VERSION:-2.4.3}"
ARCH="${ARCH:-$(dpkg --print-architecture)}"
OS="${OS:-linux}"
INSTALL_DIR="${INSTALL_DIR:-/usr/local/bin}"
DOWNLOAD_DIR="${DOWNLOAD_DIR:-/tmp}"
REPO="${REPO:-https://github.com/containerd/nerdctl}"

ARCHIVE="nerdctl-${VERSION}-${OS}-${ARCH}.tar.gz"
URL="${REPO}/releases/download/v${VERSION}/${ARCHIVE}"

curl -fSL "$URL" -o "${DOWNLOAD_DIR}/${ARCHIVE}"

sudo tar -xzf "${DOWNLOAD_DIR}/${ARCHIVE}" -C "$INSTALL_DIR" nerdctl

rm "${DOWNLOAD_DIR}/${ARCHIVE}"
EOF
chmod +x ~/install-nerdctl.sh
sudo ~/install-nerdctl.sh
sudo nerdctl info
```

note: if it has been a long time, check upstream `containerd/nerdctl` releases and update `VERSION` (`2.4.3`) or override `VERSION=...` at invocation.

add bash completions:

```bash
nerdctl completion bash | sudo install -D -m 0644 -o root -g root /dev/stdin /usr/local/share/bash-completion/completions/nerdctl
```

wrap `nerdctl` with `sudo` for non-root interactive use:

```bash
cat << 'EOF' | tee -a ~/.bashrc
nerdctl() {
    sudo /usr/local/bin/nerdctl "$@"
}
EOF
```

### verify nerdctl

```bash
sudo nerdctl info
```

expected result: no warnings at the bottom of the output.

if you see these warnings, re-check the `cmdline.txt` cgroup settings and `99-ip-forward.conf` sysctl step under `## firmware, boot config, and overclocking`:

```text
WARNING: No memory limit support
WARNING: No swap limit support
WARNING: IPv4 forwarding is disabled
```

example reference output (before fixing the warnings above):

```text
Client:
 Namespace:	default
 Debug Mode:	false

Server:
 Server Version: v2.4.3
 Storage Driver: overlayfs
 Logging Driver: json-file
 Cgroup Driver: systemd
 Cgroup Version: 2
 Plugins:
  Log:     fluentd journald json-file none syslog
  Storage: native overlayfs
 Security Options:
  seccomp
   Profile: builtin
  cgroupns
 Kernel Version:   6.18.65+rpt-rpi-2712
 Operating System: Debian GNU/Linux 13 (trixie)
 OSType:           linux
 Architecture:     aarch64
 CPUs:             4
 Total Memory:     7.869GiB
 Name:             HOSTNAME
 ID:               NERDCTL_SYSTEM_ID
```

### install buildkit

required by `nerdctl build` to build the custom frigate image with matching `hailort` `4.23.0`:

```bash
cat > ~/install-buildkit.sh << 'EOF'
#!/usr/bin/env bash
set -euo pipefail

# default to current upstream release; override via env at invocation time
BUILDKIT_VERSION="${BUILDKIT_VERSION:-v0.35.2}"
ARCH="$(dpkg --print-architecture)"

INSTALL_PREFIX="/usr/local"
SYSTEMD_DIR="/etc/systemd/system"
TARBALL="buildkit-${BUILDKIT_VERSION}.linux-${ARCH}.tar.gz"
RELEASE_URL="https://github.com/moby/buildkit/releases/download/${BUILDKIT_VERSION}/${TARBALL}"
RAW_BASE_URL="https://raw.githubusercontent.com/moby/buildkit/refs/tags/${BUILDKIT_VERSION}/examples/systemd/system"

if [[ "${EUID}" -ne 0 ]]; then
  echo "error: run this script with sudo or as root" >&2
  exit 1
fi

for cmd in curl tar dpkg systemctl; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "error: required command not found: ${cmd}" >&2
    exit 1
  fi
done

if ! command -v runc >/dev/null 2>&1 && ! command -v crun >/dev/null 2>&1; then
  echo "warning: neither runc nor crun found in PATH; default oci worker will fail to start" >&2
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "downloading ${RELEASE_URL}"
curl -fL -o "${TMP_DIR}/${TARBALL}" "${RELEASE_URL}"

echo "downloading ${RAW_BASE_URL}/buildkit.service"
curl -fL -o "${TMP_DIR}/buildkit.service" "${RAW_BASE_URL}/buildkit.service"

echo "downloading ${RAW_BASE_URL}/buildkit.socket"
curl -fL -o "${TMP_DIR}/buildkit.socket" "${RAW_BASE_URL}/buildkit.socket"

# stop socket first so incoming connections cannot reactivate buildkitd during extraction
if systemctl is-active --quiet buildkit.socket; then
  echo "stopping buildkit.socket"
  systemctl stop buildkit.socket
fi

if systemctl is-active --quiet buildkit.service; then
  echo "stopping buildkit.service"
  systemctl stop buildkit.service
fi

echo "extracting ${TARBALL} into ${INSTALL_PREFIX}"
tar -xzvf "${TMP_DIR}/${TARBALL}" -C "${INSTALL_PREFIX}" --no-same-owner

echo "installing systemd unit files into ${SYSTEMD_DIR}"
install -v -m 0644 "${TMP_DIR}/buildkit.service" "${SYSTEMD_DIR}/buildkit.service"
install -v -m 0644 "${TMP_DIR}/buildkit.socket" "${SYSTEMD_DIR}/buildkit.socket"

echo "reloading systemd and starting buildkit"
systemctl daemon-reload
systemctl enable buildkit.socket
systemctl restart buildkit.socket
systemctl restart buildkit.service

echo "installed buildkit ${BUILDKIT_VERSION}"
buildkitd --version
EOF
chmod +x ~/install-buildkit.sh
sudo ~/install-buildkit.sh
```

note: if it has been a long time, check upstream `moby/buildkit` releases and update `BUILDKIT_VERSION` (`v0.35.2`) or override `BUILDKIT_VERSION=...` at invocation.

## frigate setup

### create directories

```bash
mkdir -p ~/frigate/{config,storage,build}
cd ~/frigate/build
```

### build custom frigate image with hailort 4.23.0

the upstream frigate image ships a different hailort userspace version than the host driver, so layer `hailort` `4.23.0` onto `frigate:0.18.4`:

```bash
cat > ~/frigate/build/Dockerfile << 'EOF'
FROM ghcr.io/blakeblackshear/frigate:0.18.4

ARG HAILO_VERSION=4.23.0
ARG PIP_BREAK_SYSTEM_PACKAGES=1

RUN set -eux; \
    base_url="https://github.com/frigate-nvr/hailort/releases/download/v${HAILO_VERSION}"; \
    archive="hailort-debian12-arm64.tar.gz"; \
    wheel="hailort-${HAILO_VERSION}-cp311-cp311-linux_aarch64.whl"; \
    wget -q -O "/tmp/${archive}" "${base_url}/${archive}"; \
    wget -q -O "/tmp/${wheel}" "${base_url}/${wheel}"; \
    rm -f /usr/local/lib/libhailort.so*; \
    tar -xzf "/tmp/${archive}" --strip-components=1 -C /; \
    python3 -m pip install --no-cache-dir --no-deps "/tmp/${wheel}"; \
    ldconfig; \
    rm -f "/tmp/${archive}" "/tmp/${wheel}"; \
    test -f "/usr/local/lib/libhailort.so.${HAILO_VERSION}"; \
    ldconfig -p | grep -F "libhailort.so.${HAILO_VERSION}"; \
    python3 -c "from importlib.metadata import version; assert version('hailort') == '${HAILO_VERSION}'"; \
    python3 -c "import hailo_platform"; \
    hailortcli --version | grep -F "${HAILO_VERSION}"
EOF
```

note: if it has been a long time, check `frigate` base tag (`0.18.4`), `HAILO_VERSION` (`4.23.0`), debian base (`debian12`), and python version (`cp311`) so they match your host `hailort-pcie-driver` version and the upstream frigate image.

build the image:

```bash
sudo nerdctl build \
    --platform linux/arm64 \
    -t local/frigate:0.18.4-hailo4.23.0 ~/frigate/build
```

verify hailo access from inside the built image:

```bash
sudo nerdctl run --rm \
    --network none \
    --device /dev/hailo0 \
    --entrypoint hailortcli \
    local/frigate:0.18.4-hailo4.23.0 \
    fw-control identify
```

```bash
sudo nerdctl run --rm \
    --network none \
    --device /dev/hailo0 \
    --entrypoint python3 \
    local/frigate:0.18.4-hailo4.23.0 \
    -c 'from hailo_platform import Device; print(Device.scan())'
```

### configure compose and starter frigate config

create `~/frigate/compose.yml`:

```bash
cat > ~/frigate/compose.yml << 'EOF'
services:
  frigate:
    image: local/frigate:0.18.4-hailo4.23.0
    container_name: frigate
    pull_policy: never
    restart: unless-stopped
    stop_grace_period: 30s
    shm_size: "512mb"
    devices:
      - /dev/hailo0:/dev/hailo0
    volumes:
      - /etc/localtime:/etc/localtime:ro
      - ./config:/config
      - ./storage:/media/frigate
      - type: tmpfs
        target: /tmp/cache
        tmpfs:
          size: 1000000000
    ports:
      - "8971:8971/tcp"
      - "8554:8554/tcp"
      - "8555:8555/tcp"
      - "8555:8555/udp"
    networks:
      - frigate_net

  mediamtx:
    image: docker.io/bluenviron/mediamtx:1-rpi
    container_name: mediamtx
    restart: unless-stopped
    #network_mode: host
    privileged: true
    tmpfs:
      - /dev/shm:exec
    volumes:
      - ./config/mediamtx.yml:/mediamtx.yml:ro
      - /run/udev/:/run/udev:ro
    networks:
      - frigate_net

networks:
  frigate_net:
    driver: bridge
EOF
```

note: update the `image:` tag (`local/frigate:0.18.4-hailo4.23.0`) whenever you rebuild with a newer frigate or hailort version.

create `~/frigate/config/config.yml`:

```bash
cat > ~/frigate/config/config.yml << 'EOF'
mqtt:
  enabled: false

detectors:
  hailo:
    type: hailo8l
    device: PCIe

go2rtc:
  streams:
    pi_cam_main:
      - rtsp://mediamtx:8554/cam_main
    pi_cam_sub:
      - rtsp://mediamtx:8554/cam_sub
    cam1:
      - rtsp://<cam1_USERNAME>:<cam1_PASSWD>@<cam1_IP_ADDR>/ch0#timeout=30
    cam1_sub:
      - rtsp://<cam1_USERNAME>:<cam1_PASSWD>@<cam1_IP_ADDR>/ch1#timeout=30
    cam2:
      - rtsp://<cam2_USERNAME>:<cam2_PASSWD>@<cam2_IP_ADDR>/ch0#timeout=30
    cam2_sub:
      - rtsp://<cam2_USERNAME>:<cam2_PASSWD>@<cam2_IP_ADDR>/ch1#timeout=30
    cam3:
      - rtsp://<cam3_USERNAME>:<cam3_PASSWD>@<cam3_IP_ADDR>/ch0#timeout=30
    cam3_sub:
      - rtsp://<cam3_USERNAME>:<cam3_PASSWD>@<cam3_IP_ADDR>/ch1#timeout=30

cameras:
  pi_cam:
    ffmpeg:
      inputs:
        - path: rtsp://127.0.0.1:8554/pi_cam_main
          input_args: preset-rtsp-restream
          roles:
            - record
        - path: rtsp://127.0.0.1:8554/pi_cam_sub
          input_args: preset-rtsp-restream
          roles:
            - detect
    live:
      streams:
        Main Stream: pi_cam_main
        Sub Stream: pi_cam_sub
    detect:
      width: 640
      height: 360
      fps: 5
    record:
      enabled: true

  cam1:
    ffmpeg:
      inputs:
        - path: rtsp://127.0.0.1:8554/cam1
          input_args: preset-rtsp-restream
          roles:
            - record
        - path: rtsp://127.0.0.1:8554/cam1_sub
          input_args: preset-rtsp-restream
          roles:
            - detect
    onvif:
      host: <cam1_IP_ADDR>
      port: 80
      user: <cam1_USERNAME>
      password: <cam1_PASSWD>
    live:
      streams:
        Main Stream: cam1
        Sub Stream: cam1_sub
    detect:
      fps: 5
    record:
      enabled: true

  cam2:
    ffmpeg:
      inputs:
        - path: rtsp://127.0.0.1:8554/cam2
          input_args: preset-rtsp-restream
          roles:
            - record
        - path: rtsp://127.0.0.1:8554/cam2_sub
          input_args: preset-rtsp-restream
          roles:
            - detect
    onvif:
      host: <cam2_IP_ADDR> 
      port: 80
      user: <cam2_USERNAME>
      password: <cam2_PASSWD>
    live:
      streams:
        Main Stream: cam2
        Sub Stream: cam2_sub
    detect:
      fps: 5
    record:
      enabled: true

  cam3:
    ffmpeg:
      inputs:
        - path: rtsp://127.0.0.1:8554/cam3
          input_args: preset-rtsp-restream
          roles:
            - record
        - path: rtsp://127.0.0.1:8554/cam3_sub
          input_args: preset-rtsp-restream
          roles:
            - detect
    onvif:
      host: <cam3_IP_ADDR>
      port: 80
      user: <cam3_USERNAME>
      password: <cam3_PASSWD>
    live:
      streams:
        Main Stream: cam3
        Sub Stream: cam3_sub
    detect:
      fps: 5
    record:
      enabled: true

version: 0.18-0
EOF
```

create the `~/frigate/config/mediamtx.yml` file to stream video from the pi camera:

```bash
cat > ~/frigate/config/mediamtx.yml << 'EOF'
# minimal mediamtx config for frigate sidecar
logLevel: warn

rtsp: yes
rtspAddress: :8554
rtspTransports: [tcp]

rtmp: no
hls: no
webrtc: no
srt: no

paths:
  cam_main:
    source: rpiCamera
    rpiCameraCamID: 0
    rpiCameraWidth: 2304
    rpiCameraHeight: 1296
    rpiCameraFPS: 15
    rpiCameraCodec: softwareH264
    rpiCameraBitrate: 6000000
    rpiCameraIDRPeriod: 30
    rpiCameraAfMode: continuous
    rpiCameraVFlip: true

  cam_sub:
    source: rpiCamera
    rpiCameraCamID: 0
    rpiCameraSecondary: true
    rpiCameraWidth: 640
    rpiCameraHeight: 360
    rpiCameraFPS: 5
    rpiCameraCodec: softwareH264
    rpiCameraBitrate: 500000
    rpiCameraIDRPeriod: 15
    rpiCameraVFlip: true
EOF
```

validate the compose file:

```bash
cd ~/frigate
sudo nerdctl compose config
```

### start frigate and verify kernel stability

**IMPORTANT**: `logs -f` below on first run is how the webUI password is acquired

```bash
cd ~/frigate
sudo nerdctl compose up -d
sudo nerdctl compose logs -f
```

web interface: `https://<PI-5-IP (raspberry pi 5 ip address)>:8971`


### notes

- **patch scope**: the `vdma-mmap-lock.patch` fix is a community-tested workaround backported from upstream PR #65 for the `hailo_pci` `4.23.0` mmap locking defect, not a general hailo driver repair.
- **ESD sensitivity**: while setting up the pi camera module 3 wide, touching the pi in a high-static environment repeatedly crashed both the camera and wi-fi. wearing an anti-static wrist strap stopped the crashes completely. handle the exposed board and camera ribbon with ESD protection.

&nbsp;

**466f724a616e6574**
