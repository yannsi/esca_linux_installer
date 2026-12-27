#!/usr/bin/env bash
# ============================================
#  install.sh の単体テスト
# ============================================
# install.sh の関数だけを読み込み（main は実行されない）、
# 過去に不具合が出た箇所を中心に、入力と結果の組み合わせを確かめる。
# root 権限・ネットワーク・Arch Linux は不要。
#
# 使い方: bash tests/unit.sh

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0

ok()   { PASS=$((PASS + 1)); printf '  OK   %s\n' "$1"; }
ng()   { FAIL=$((FAIL + 1)); printf '  NG   %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; return 0; }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else ng "$1" "期待: [$3] / 実際: [$2]"; fi; }
section() { printf '\n== %s\n' "$1"; }

# 関数を読み込む（install.sh の set -euo pipefail はテスト側では外す）
# shellcheck source=../install.sh
source "${ROOT_DIR}/install.sh"
set +euo pipefail
CONFIG[log_file]="$(mktemp)"

# --------------------------------------------
section "GPU 判定 (_detect_gpu)"
# 「compatible」「Communication」に含まれる "ati" で AMD と誤判定していた不具合の回帰テスト
intel='00:02.0 VGA compatible controller [0300]: Intel Corporation HD Graphics 620 [8086:5916] (rev 02)'
amd='06:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Navi 23 [Radeon RX 6600] [1002:73ff]'
rtx='01:00.0 3D controller [0302]: NVIDIA Corporation TU117M [GeForce GTX 1650 Mobile] [10de:1f91] (rev a1)'
gtx1060='01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GP106 [GeForce GTX 1060 6GB] [10de:1c03] (rev a1)'
virtio='00:01.0 VGA compatible controller [0300]: Red Hat, Inc. Virtio 1.0 GPU [1af4:1050] (rev 01)'
eq "Intel 内蔵 GPU は intel"                 "$(_detect_gpu "$intel" none)" "intel|Intel"
eq "AMD は amdgpu"                          "$(_detect_gpu "$amd" none)" "amdgpu|AMD"
eq "Intel + RTX のハイブリッドは nvidia"     "$(_detect_gpu "$intel"$'\n'"$rtx" none)" "nvidia|NVIDIA"
eq "GTX 1060（Pascal）は nouveau"           "$(_detect_gpu "$gtx1060" none)" "nouveau|NVIDIA（Pascal 以前の世代）"
eq "QEMU/KVM は virtual"                    "$(_detect_gpu "$virtio" kvm)" "virtual|仮想環境 (kvm)"
eq "仮想環境は GPU 名より優先"               "$(_detect_gpu "$intel" oracle)" "virtual|仮想環境 (oracle)"
eq "判定できない GPU は空"                   "$(_detect_gpu '00:01.0 VGA compatible controller [0300]: Matrox G200eR2 [102b:0534]' none)" "|"
eq "表示デバイスが無ければ空"                "$(_detect_gpu '' none)" "|"
# ハイブリッド構成で内蔵側のドライバが抜けていた不具合の回帰テスト
amd_igpu='05:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Rembrandt [Radeon 680M] [1002:1681] (rev c8)'
eq "Intel + NVIDIA の内蔵側は intel"         "$(_detect_igpu "$intel"$'\n'"$rtx")" "intel"
eq "AMD 内蔵 + NVIDIA の内蔵側は amdgpu"     "$(_detect_igpu "$amd_igpu"$'\n'"$rtx")" "amdgpu"
eq "NVIDIA 単独なら内蔵側は空"               "$(_detect_igpu "$rtx")" ""
eq "AMD + Intel の内蔵側は intel"            "$(_detect_igpu "$intel"$'\n'"$amd" amdgpu)" "intel"
eq "AMD 単独なら内蔵側は空"                  "$(_detect_igpu "$amd" amdgpu)" ""
_hl=$(CONFIG[gpu_driver]=amdgpu; CONFIG[gpu_igpu]=intel; _l=(); _collect_pacstrap_pkgs _l quiet; echo " ${_l[*]} ")
if [[ "$_hl" == *" vulkan-radeon "* && "$_hl" == *" vulkan-intel "* && "$_hl" == *" intel-media-driver "* ]]; then
  ok "AMD + Intel では両方のドライバーが入る"; else ng "AMD + Intel では両方のドライバーが入る" "$_hl"; fi

# --------------------------------------------
section "パーティション名 (part_suffix)"
eq "SATA: sda → sda1"           "$(part_suffix /dev/sda 1)" "/dev/sda1"
eq "NVMe: nvme0n1 → nvme0n1p2"  "$(part_suffix /dev/nvme0n1 2)" "/dev/nvme0n1p2"
eq "eMMC: mmcblk0 → mmcblk0p1"  "$(part_suffix mmcblk0 1)" "/dev/mmcblk0p1"

# --------------------------------------------
section "ユーザー名の予約語 (_is_reserved_username)"
for u in root bin wheel audio sddm greeter systemd-network; do
  if _is_reserved_username "$u"; then ok "「$u」は使えない"; else ng "「$u」は使えない"; fi
done
for u in sk taro yamada2; do
  if _is_reserved_username "$u"; then ng "「$u」は使える"; else ok "「$u」は使える"; fi
done

# --------------------------------------------
section "表示幅 (_dispw)"
for loc in C C.UTF-8; do
  eq "半角のみ ($loc)"     "$(LC_ALL=$loc _dispw 'abc')" "3"
  eq "全角のみ ($loc)"     "$(LC_ALL=$loc _dispw 'ディスク')" "8"
  eq "全角と半角 ($loc)"   "$(LC_ALL=$loc _dispw 'GPU ドライバ')" "12"
done

# --------------------------------------------
section "日本語表示ラベル (_label)"
# 選択肢として出しうる値が、内部コードのまま画面に出ないこと
for pair in partition_scheme:auto_noswap partition_scheme:auto_swap partition_scheme:manual \
            boot_mode:uefi boot_mode:bios \
            desktop:none desktop:kde desktop:gnome desktop:xfce desktop:budgie desktop:cosmic desktop:hyprland desktop:niri \
            dm:sddm dm:gdm dm:lightdm dm:cosmic-greeter dm:greetd dm:none \
            gpu_driver:nvidia gpu_driver:nouveau gpu_driver:amdgpu gpu_driver:intel gpu_driver:virtual gpu_driver:none gpu_driver:portable \
            wifi_backend:none config_source:host config_source:git config_source:none \
            kde_apps:minimal kde_apps:standard kde_apps:full; do
  kind="${pair%%:*}"; val="${pair#*:}"
  label="$(_label "$kind" "$val")"
  # 大文字小文字だけの違い（cosmic → COSMIC 等）は表示名として正しいので許容する
  if [[ -n "$label" && "$label" != "$val" ]]; then ok "$kind=$val → $label"; else ng "$kind=$val が日本語表示になっていない" "$label"; fi
done

# --------------------------------------------
section "initramfs のドロップイン (_initramfs_dropin_body)"
eq "追加設定が無い構成ではドロップインを作らない" "$(_initramfs_dropin_body ext4 intel '')" ""

body="$(_initramfs_dropin_body btrfs nvidia /dev/sda2)"
apply() { # $1: 既定の HOOKS
  bash -c 'set -eu; MODULES=(); HOOKS=('"$1"'); eval "$2"; echo "MODULES=${MODULES[*]}|HOOKS=${HOOKS[*]}"' _ "$1" "$body"
}
udev_hooks='base udev autodetect microcode modconf kms keyboard keymap consolefont block filesystems fsck'
sd_hooks='base systemd autodetect microcode modconf kms keyboard sd-vconsole block filesystems fsck'
eq "従来型 initramfs: btrfs/NVIDIA を追加・kms を除去・resume を追加" "$(apply "$udev_hooks")" \
  "MODULES=btrfs nvidia nvidia_modeset nvidia_uvm nvidia_drm|HOOKS=base udev autodetect microcode modconf keyboard keymap consolefont block resume filesystems fsck"
eq "systemd 型 initramfs: resume は追加しない" "$(apply "$sd_hooks")" \
  "MODULES=btrfs nvidia nvidia_modeset nvidia_uvm nvidia_drm|HOOKS=base systemd autodetect microcode modconf keyboard sd-vconsole block filesystems fsck"
body="$(_initramfs_dropin_body ext4 intel /dev/sda2)"
eq "resume は二重に追加しない" "$(apply "${udev_hooks/filesystems/resume filesystems}")" \
  "MODULES=|HOOKS=base udev autodetect microcode modconf kms keyboard keymap consolefont block resume filesystems fsck"

# 持ち歩き用: autodetect を外さないと、別の PC ではルートのディスクを見つけられず起動できない
body="$(_initramfs_dropin_body ext4 portable '' yes)"
eq "持ち歩き用は autodetect を外す（systemd 型）" "$(apply "$sd_hooks")" \
  "MODULES=|HOOKS=base systemd microcode modconf kms keyboard sd-vconsole block filesystems fsck"
eq "持ち歩き用は autodetect を外す（従来型）" "$(apply "$udev_hooks")" \
  "MODULES=|HOOKS=base udev microcode modconf kms keyboard keymap consolefont block filesystems fsck"
eq "持ち歩き用でなければ autodetect は残す（ドロップインを作らない）" "$(_initramfs_dropin_body ext4 intel '' no)" ""

# --------------------------------------------
section "起動メニューの待ち時間 (_boot_menu_timeout)"
eq "Windows と共存しないなら 1 秒" "$(CONFIG[dualboot_windows]=no; _boot_menu_timeout)" "1"
eq "Windows と共存するなら 5 秒"   "$(CONFIG[dualboot_windows]=yes; _boot_menu_timeout)" "5"

# --------------------------------------------
section "持ち歩き用 (portable)"
_has() { [[ " $1 " == *" $2 "* ]]; }
eq "共有領域: 120GB の SSD（約111GiB）は 25GB をすすめる"  "$(_share_size_suggest 111)" "25|78"
eq "共有領域: 64GiB は 15GB"                              "$(_share_size_suggest 64)" "15|31"
eq "共有領域: root が 32GiB を切らない範囲に収める"        "$(_share_size_suggest 40)" "7|7"
eq "共有領域: 小さすぎるディスクでは作らない"              "$(_share_size_suggest 30)" "0|0"
eq "共有領域の番号: swap なしは 3番"   "$(CONFIG[partition_scheme]=auto_noswap; _share_part_number)" "3"
eq "共有領域の番号: swap ありは 4番"   "$(CONFIG[partition_scheme]=auto_swap; _share_part_number)" "4"
_fl=$(_share_fstab_line ABCD-1234)
if [[ "$_fl" == "UUID=ABCD-1234  /media/share  exfat  "*nofail* ]]; then ok "共有領域の fstab は nofail 付き（壊れても起動は止めない）"; else ng "共有領域の fstab は nofail 付き" "$_fl"; fi
if [[ "$_fl" == *uid=1000,gid=1000* ]]; then ok "共有領域は最初のユーザーが書き込める"; else ng "共有領域は最初のユーザーが書き込める" "$_fl"; fi
_pp=$(CONFIG[portable]=yes; CONFIG[gpu_driver]=portable; CONFIG[cpu_vendor]=GenuineIntel; _l=(); _collect_pacstrap_pkgs _l quiet; echo "${_l[*]}")
if _has "$_pp" intel-ucode && _has "$_pp" amd-ucode; then ok "持ち歩き用はマイクロコードを両方入れる"; else ng "持ち歩き用はマイクロコードを両方入れる" "$_pp"; fi
if _has "$_pp" vulkan-intel && _has "$_pp" vulkan-radeon && _has "$_pp" vulkan-nouveau && _has "$_pp" intel-media-driver; then
  ok "持ち歩き用は Intel / AMD / NVIDIA のドライバを全部入れる"
else
  ng "持ち歩き用は Intel / AMD / NVIDIA のドライバを全部入れる" "$_pp"
fi
if _has "$_pp" nvidia-open; then ng "持ち歩き用は nvidia-open を入れない（nouveau を止めてしまう）" "$_pp"; else ok "持ち歩き用は nvidia-open を入れない（nouveau を止めてしまう）"; fi
_np=$(CONFIG[portable]=no; CONFIG[gpu_driver]=intel; CONFIG[cpu_vendor]=GenuineIntel; _l=(); _collect_pacstrap_pkgs _l quiet; echo "${_l[*]}")
if _has "$_np" amd-ucode; then ng "持ち歩き用でなければ AMD のマイクロコードは入れない" "$_np"; else ok "持ち歩き用でなければ AMD のマイクロコードは入れない"; fi

# --------------------------------------------
section "確認画面 (show_summary)"
CONFIG[disk]=/dev/nvme0n1; CONFIG[partition_scheme]=auto_noswap; CONFIG[hostname]=esca
CONFIG[boot_mode]=uefi; CONFIG[desktop]=cosmic; CONFIG[dm]=sddm; CONFIG[gpu_driver]=intel
CONFIG[wifi_backend]=iwd; CONFIG[users_count]=2
CONFIG[users]="sk|x|yes|bash|wheel
taro|y|no|zsh|wheel"
CONFIG[extra_pkgs]="htop btop"
clear() { :; }
summary="$(show_summary 2>&1 | sed 's/\x1b\[[0-9;]*[mK]//g')"
lines=$(printf '%s\n' "$summary" | wc -l)
maxw=0
# 区切り線（━ ─）は端末では半角幅だが _dispw は全角扱いするため除外する
while IFS= read -r l; do
  [[ "$l" =~ ^[[:space:]]*(━|─)+$ ]] && continue
  w=$(_dispw "$l"); (( w > maxw )) && maxw=$w
done <<< "$summary"
if (( lines <= 30 )); then ok "30行以内に収まる（${lines}行）"; else ng "30行以内に収まる" "${lines}行"; fi
if (( maxw <= 80 )); then ok "80桁以内に収まる（最大${maxw}桁）"; else ng "80桁以内に収まる" "最大${maxw}桁"; fi
if grep -q 'auto_noswap\|uefi' <<< "$summary"; then ng "内部値（auto_noswap 等）が出ていない"; else ok "内部値（auto_noswap 等）が出ていない"; fi
last_info=$(grep -n 'ディスク' <<< "$summary" | tail -n1 | cut -d: -f1)
if (( lines - last_info <= 6 )); then ok "消去されるディスクが画面の下の方にある"; else ng "消去されるディスクが画面の下の方にある" "${last_info}行目 / ${lines}行"; fi
# 持ち歩き用（行が増える構成）でも画面に収まること
_ps_summary="$(CONFIG[portable]=yes; CONFIG[share_size_gib]=25; CONFIG[gpu_driver]=portable; show_summary 2>&1 | sed 's/\x1b\[[0-9;]*[mK]//g')"
_ps_lines=$(printf '%s\n' "$_ps_summary" | wc -l)
_ps_maxw=0
while IFS= read -r l; do
  [[ "$l" =~ ^[[:space:]]*(━|─)+$ ]] && continue
  w=$(_dispw "$l"); (( w > _ps_maxw )) && _ps_maxw=$w
done <<< "$_ps_summary"
if (( _ps_lines <= 30 && _ps_maxw <= 80 )); then ok "持ち歩き用でも 30行・80桁に収まる（${_ps_lines}行・最大${_ps_maxw}桁）"; else ng "持ち歩き用でも 30行・80桁に収まる" "${_ps_lines}行・最大${_ps_maxw}桁"; fi
if grep -q '持ち歩き用' <<< "$_ps_summary" && grep -q '共有 25GB' <<< "$_ps_summary"; then ok "持ち歩き用と共有領域が確認画面に出る"; else ng "持ち歩き用と共有領域が確認画面に出る"; fi

# --------------------------------------------
section "標準コンソール用の記号 (TERM=linux)"
eq "TERM=linux では [OK]"       "$(TERM=linux bash -c "source '${ROOT_DIR}/install.sh'; echo \"\$ICON_OK\$ICON_WARN\$ICON_ERR\"")" "[OK][!!][NG]"
eq "それ以外の端末では記号"       "$(TERM=xterm-256color bash -c "source '${ROOT_DIR}/install.sh'; echo \"\$ICON_OK\$ICON_WARN\$ICON_ERR\"")" "✔⚠✘"

# --------------------------------------------
section "niri の壁紙行の重複防止 (_conf_append_once)"
# dotfiles の wallpaper_restore.sh 経由の行があるのに固定画像の swaybg を
# 追記してしまい、選んだ壁紙が再ログインで戻っていた不具合の回帰テスト
_kdl="$(mktemp)"
_swaybg_line='spawn-at-startup "swaybg" "-i" "/usr/share/backgrounds/esca/esca.png" "-m" "fill"'
printf '%s\n' 'spawn-at-startup "sh" "-c" "bash $HOME/.config/waybar/scripts/wallpaper_restore.sh"' > "$_kdl"
_conf_append_once "$_kdl" "$NIRI_WALLPAPER_SPAWN_RE" "$_swaybg_line"
eq "wallpaper_restore.sh の行があれば swaybg を追記しない" "$(grep -c swaybg "$_kdl")" "0"
printf '%s\n' 'spawn-at-startup "waybar"' '// spawn-at-startup "swaybg" "-c" "#000000"' > "$_kdl"
_conf_append_once "$_kdl" "$NIRI_WALLPAPER_SPAWN_RE" "$_swaybg_line"
eq "コメントアウトされた swaybg 行は「設定済み」扱いにしない" "$(grep -c '^spawn-at-startup "swaybg"' "$_kdl")" "1"
_conf_append_once "$_kdl" "$NIRI_WALLPAPER_SPAWN_RE" "$_swaybg_line"
eq "swaybg の行があれば二重に追記しない" "$(grep -c '^spawn-at-startup "swaybg"' "$_kdl")" "1"
rm -f "$_kdl"

# --------------------------------------------
section "pacman.conf の調整 (tune_pacman_conf)"
# pacman 7 以降は ParallelDownloads が最初から有効な状態で配布される
_conf=$(mktemp)
printf '[options]\n#Color\nParallelDownloads = 5\n' > "$_conf"
tune_pacman_conf "$_conf"
eq "有効な ParallelDownloads も 10 にする" "$(grep '^ParallelDownloads' "$_conf")" "ParallelDownloads = 10"
eq "Color を有効にする"                    "$(grep -c '^Color$' "$_conf")" "1"
printf '[options]\n#ParallelDownloads = 5\n' > "$_conf"
tune_pacman_conf "$_conf"
eq "コメントアウトされた ParallelDownloads も 10 にする" "$(grep '^ParallelDownloads' "$_conf")" "ParallelDownloads = 10"
rm -f "$_conf"

# --------------------------------------------
section "パッケージ一覧 (_collect_pacstrap_pkgs / _desktop_pkg_lists)"
_has() { [[ " $1 " == *" $2 "* ]]; }
_pl=$(CONFIG[gpu_driver]=nvidia; CONFIG[jp_ime]=fcitx5-mozc; _l=(); _collect_pacstrap_pkgs _l quiet; echo "${_l[*]}")
if _has "$_pl" nvidia-open; then ok "NVIDIA は nvidia-open"; else ng "NVIDIA は nvidia-open" "$_pl"; fi
if _has "$_pl" nvidia; then ng "旧名 nvidia を入れない" "$_pl"; else ok "旧名 nvidia を入れない"; fi
_hl=$(CONFIG[gpu_driver]=nvidia; CONFIG[gpu_igpu]=intel; _l=(); _collect_pacstrap_pkgs _l quiet; echo "${_l[*]}")
if _has "$_hl" nvidia-open && _has "$_hl" vulkan-intel && _has "$_hl" intel-media-driver; then ok "Intel + NVIDIA は内蔵側のドライバも入る"; else ng "Intel + NVIDIA は内蔵側のドライバも入る" "$_hl"; fi
if _has "$_pl" vulkan-intel; then ng "NVIDIA 単独では Intel 用を入れない" "$_pl"; else ok "NVIDIA 単独では Intel 用を入れない"; fi
if _has "$_pl" fcitx5-mozc; then ok "fcitx5-mozc が入る"; else ng "fcitx5-mozc が入る" "$_pl"; fi
if [[ "$_pl" == *ibus* ]]; then ng "AUR にしかない ibus-mozc を入れない" "$_pl"; else ok "AUR にしかない ibus-mozc を入れない"; fi
eq "quiet では何も表示しない" "$(_l=(); _collect_pacstrap_pkgs _l quiet)" ""
_dl=$(CONFIG[desktop]=gnome; CONFIG[dm]=gdm; _c=(); _d=(); _desktop_pkg_lists _c _d; echo "${_d[*]}|${_c[*]}")
if _has "${_dl%%|*}" gnome; then ok "GNOME 本体が入る"; else ng "GNOME 本体が入る" "$_dl"; fi
if _has "${_dl#*|}" gnome-keyring && _has "${_dl#*|}" gdm; then ok "GNOME の共通側に gnome-keyring と gdm"; else ng "GNOME の共通側に gnome-keyring と gdm" "$_dl"; fi
_dl=$(CONFIG[desktop]=niri; CONFIG[dm]=none; _c=(); _d=(); _desktop_pkg_lists _c _d; echo "${_d[*]}")
if _has "$_dl" zenity && _has "$_dl" niri; then ok "niri は Waybar 依存も含む"; else ng "niri は Waybar 依存も含む" "$_dl"; fi

# --------------------------------------------
section "ディスク消去前のパッケージ確認 (_preflight_pkgs)"
# pacman を偽物の関数に差し替えて、見つからないパッケージがあると止まることを確かめる
_out=$(
  pacman() {
    case "$*" in
      *-Sy*) return 0 ;;
      *-Sp*) echo "error: target not found: nosuchpkg" >&2; return 1 ;;
    esac
  }
  CONFIG[dry_run]=no; CONFIG[desktop]=none
  _preflight_pkgs 2>&1
); _rc=$?
eq "見つからないパッケージがあれば止まる" "$_rc:$(grep -c '公式リポジトリに見つかりません: nosuchpkg' <<< "$_out")" "1:1"
_out=$(
  pacman() {
    case "$*" in
      *-Sy*) return 0 ;;
      *-Sp*) echo "error: unresolvable package conflicts detected" >&2; return 1 ;;
    esac
  }
  CONFIG[dry_run]=no; CONFIG[desktop]=none
  _preflight_pkgs 2>&1
); _rc=$?
eq "名前以外の問題では止めない（警告のみ）" "$_rc:$(grep -c '確認できない項目があります' <<< "$_out")" "0:1"

# --------------------------------------------
section "コマンドライン引数"
_out=$(bash "${ROOT_DIR}/install.sh" --dryrun 2>&1); _rc=$?
eq "打ち間違い（--dryrun）は起動せずに止まる" "$_rc:$(grep -c '不明なオプションです: --dryrun' <<< "$_out")" "1:1"
_out=$(bash "${ROOT_DIR}/install.sh" --help 2>&1); _rc=$?
eq "--help は使い方を出して終わる" "$_rc:$(grep -c '使い方:' <<< "$_out")" "0:1"

# --------------------------------------------
section "画面の文言"
# 確認は y / n で答える方式なので、「はい」「いいえ」を選ぶような案内を出さない
# （以前は「『はい』にすると…」と表示していて、何を入力すればよいか迷う形だった）
_yn=$(grep -nE '「(はい|いいえ)」' "${ROOT_DIR}/install.sh" | grep -vE '^[0-9]+:[[:space:]]*#' || true)
if [[ -z "$_yn" ]]; then ok "案内は y / n で書く（「はい」「いいえ」と書かない）"; else ng "案内は y / n で書く（「はい」「いいえ」と書かない）" "$_yn"; fi

# --------------------------------------------
section "ホストの swap を混ぜない (_drop_host_swaps / _find_target_swap)"
_fstab='# /dev/sdb2
UUID=root-uuid  /  ext4  rw  0 1

# /dev/nvme0n1p3
UUID=host-uuid  none  swap  defaults,pri=-2  0 0

/dev/zram0  none  swap  defaults,pri=100  0 0

/swapfile  none  swap  defaults,pri=-3  0 0

# /dev/sdb3
UUID=new-uuid  none  swap  defaults,pri=-4  0 0'
HOST_SWAPS=$'/dev/nvme0n1p3 host-uuid\n/dev/zram0\n/swapfile'
_out=$(_drop_host_swaps /dev/sdb3 <<< "$_fstab")
eq "残る swap はインストール先のものだけ" "$(awk '$3 == "swap" {print $1}' <<< "$_out")" "UUID=new-uuid"
eq "消した行のコメントは残らず、ほかのコメントは残る" "$(grep '^#' <<< "$_out" | tr '\n' ' ')" "# /dev/sdb2 # /dev/sdb3 "
eq "root の行はそのまま" "$(grep -c '^UUID=root-uuid  /  ext4  rw  0 1$' <<< "$_out")" "1"
HOST_SWAPS=$'/dev/sdb3 new-uuid'
eq "インストール先の swap は、起動前から有効でも残す" "$(_drop_host_swaps /dev/sdb3 <<< "$_fstab" | grep -c new-uuid)" "1"
HOST_SWAPS=""
eq "ホストに swap が無ければ何も変えない" "$(_drop_host_swaps "" <<< "$_fstab")" "$_fstab"
_find() ( lsblk() { printf '/dev/sdb\n/dev/sdb2\n/dev/sdb3\n'; }
          HOST_SWAPS="$1"; shift; _names=("$@"); swapon() { printf '%s\n' "${_names[@]}"; }; _find_target_swap /dev/sdb )
eq "ホストの swap は検出しない"             "$(_find '/dev/zram0' /dev/zram0)" ""
eq "ホストの swap を飛ばして選ぶ"           "$(_find '/dev/zram0' /dev/zram0 /dev/sdb3)" "/dev/sdb3"
eq "インストール先のディスクなら起動前からでも選ぶ" "$(_find '/dev/sdb3 new-uuid' /dev/sdb3)" "/dev/sdb3"
eq "後から有効にした別ディスクの swap も選ぶ" "$(_find '' /dev/sdc1)" "/dev/sdc1"

# --------------------------------------------
section "btrfs の起動パラメータ (_btrfs_rootflags)"
_rf() ( CONFIG[fs_type]="$1"; CONFIG[dry_run]=no; _root="$2"; findmnt() { echo "$_root"; }; _btrfs_rootflags )
eq "@ でマウント（自動の構成）"       "$(_rf btrfs /@)" " rootflags=subvol=@"
eq "別名のサブボリュームに合わせる"   "$(_rf btrfs /root)" " rootflags=subvol=root"
eq "サブボリュームなし"               "$(_rf btrfs /)" " rootflags=subvol=/"
eq "ext4 では付けない"                "$(_rf ext4 /)" ""

# --------------------------------------------
section "その他"
eq "_join: 区切りでつなぐ"      "$(_join '、' Chrome yay OpenSSH)" "Chrome、yay、OpenSSH"
eq "_join: 空なら「なし」"      "$(_join '、')" "なし"
INSTALL_START=""; NOTICES=()
print_warn "開始前の警告" > /dev/null
INSTALL_START=1
print_warn "後で必要な案内" > /dev/null
print_warn "ドライランのためスキップ" > /dev/null
eq "完了画面用の注意事項は開始後・ドライラン以外だけ集める" "${#NOTICES[@]}:${NOTICES[0]:-}" "1:後で必要な案内"

# --------------------------------------------
section "バージョン比較 (_version_ge)"
# Hyprland 0.57 で .conf が読まれなくなった判定に使う。pacman の版表記（-1 付き）でも正しく比べられること
_vge() { _version_ge "$1" "$2" && echo yes || echo no; }
eq "0.57.1-1 は 0.57.0 以上"   "$(_vge 0.57.1-1 0.57.0)" "yes"
eq "0.57.0-1 は 0.57.0 以上"   "$(_vge 0.57.0-1 0.57.0)" "yes"
eq "0.56.2-1 は 0.57.0 未満"   "$(_vge 0.56.2-1 0.57.0)" "no"
eq "0.55.4-1 は 0.55.0 以上"   "$(_vge 0.55.4-1 0.55.0)" "yes"
eq "0.54.3-1 は 0.55.0 未満"   "$(_vge 0.54.3-1 0.55.0)" "no"

rm -f "${CONFIG[log_file]}"
printf '\n結果: 成功 %d 件 / 失敗 %d 件\n' "$PASS" "$FAIL"
[[ "$FAIL" -eq 0 ]]
