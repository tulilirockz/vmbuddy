#!/usr/bin/env bash

VMBUDDY_BINARY_NAME="vmbuddy"

set -eo pipefail

invalid_args_die() {
  printf >&2 "%s" "ERROR: Invalid number of arguments\n"
  exit 1
}


invalid_args_check() {
  USER_VALUE="${1}"
  shift
  INVALID=1
  for expected_value in "${@}"; do
    [ "${expected_value}" == "${USER_VALUE}" ] && INVALID=0
  done

  if [ "${INVALID}" == 1 ] ; then
    printf >&2 "%s" "ERROR: Invalid argument specified for flag, expected: ${*}\n"
    exit 1
  fi
}

system_or_fallback() {
  BINARY_TO_CHECK=$1
  FALLBACK_BINARY=$2
  shift
  shift
  if [ "$VMBUDDY_AUTODETECT_QEMU" == "1" ] && command -v "$BINARY_TO_CHECK" &>/dev/null ; then
    echo "$BINARY_TO_CHECK"
    return
  fi
  echo "$FALLBACK_BINARY"
}

QEMU_RUNNER_UEFI_BINARY="${QEMU_RUNNER_UEFI_BINARY:-}"
QEMU_RUNNER_CPUS="${QEMU_RUNNER_CPUS:-$(($(nproc) / 2))}"
QEMU_RUNNER_RAM="${QEMU_RUNNER_RAM:-4G}"
QEMU_RUNNER_AUDIO_TYPE="${QEMU_RUNNER_AUDIO_TYPE:-pipewire}"
QEMU_RUNNER_ACCELERATION_TYPE="${QEMU_RUNNER_ACCELERATION_TYPE:-"native-drm"}"
QEMU_RUNNER_DISPLAY_TYPE="${QEMU_RUNNER_DISPLAY_TYPE:-gtk}"
QEMU_RUNNER_DRY_RUN="${QEMU_RUNNER_DRY_RUN:-0}"
QEMU_RUNNER_MACHINE_TYPE="${QEMU_RUNNER_MACHINE_TYPE:-uefi}"
QEMU_EXTRA_ARGS="${QEMU_EXTRA_ARGS:-}"
QEMU_RUNNER_IMAGE_FILES=( ${QEMU_RUNNER_IMAGE_FILES} )
QEMU_RUNNER_VOLUMES=( ${QEMU_RUNNER_VOLUMES} )
QEMU_RUNNER_PORTS=( ${QEMU_RUNNER_PORTS} )
QEMU_RUNNER_SECURE_BOOT="${QEMU_RUNNER_SECURE_BOOT:-1}"
QEMU_RUNNER_OVERWRITE_NVRAM="${QEMU_RUNNER_OVERWRITE_NVRAM:-0}"
QEMU_RUNNER_SECURE_BOOT_NVRAM_FILE="${QEMU_RUNNER_SECURE_BOOT_NVRAM_FILE:-${XDG_DATA_DIR:-$HOME/.local/share}/vmbuddy/nvram.fd}"
QEMU_RUNNER_SECURE_BOOT_VARS_FILE="${QEMU_RUNNER_SECURE_BOOT_VARS_FILE:-}"
VMBUDDY_AUTODETECT_QEMU="${VMBUDDY_AUTODETECT_QEMU:-1}"
QEMU_RUNNER_TPM2="${QEMU_RUNNER_TPM2:-1}"
QEMU_RUNNER_TPM_STATE_DIR="${QEMU_RUNNER_TPM_STATE_DIR:-${XDG_DATA_DIR:-$HOME/.local/share}/vmbuddy/tpmstate}"
QEMU_RUNNER_SWTPM_BINARY="${QEMU_RUNNER_SWTPM_BINARY:-$(system_or_fallback "swtpm" "flatpak run --command=swtpm org.virt_manager.virt-manager")}"
QEMU_RUNNER_SWTPM_SETUP_BINARY="${QEMU_RUNNER_SWTPM_SETUP_BINARY:-$(system_or_fallback "swtpm_setup" "flatpak run --command=swtpm_setup org.virt_manager.virt-manager")}"
QEMU_RUNNER_VSOCK="${QEMU_RUNNER_VSOCK:-1}"
QEMU_RUNNER_VSOCK_CID="${QEMU_RUNNER_VSOCK_CID:-$(seq 1 9 | shuf | tr -d '\n')}"
QEMU_RUNNER_NETWORK="${QEMU_RUNNER_NETWORK:-1}"
QEMU_RUNNER_SANDBOX="${QEMU_RUNNER_SANDBOX:-1}"
QEMU_RUNNER_ARCHITECTURE="${QEMU_RUNNER_ARCHITECTURE:-$(uname -m)}"
QEMU_RUNNER_BINARY="${QEMU_RUNNER_BINARY:-$(system_or_fallback "qemu-system-${QEMU_RUNNER_ARCHITECTURE}" "flatpak run --command=qemu-system-${QEMU_RUNNER_ARCHITECTURE} org.virt_manager.virt-manager")}"
VMBUDDY_CREATE_IMAGE_FILES="${VMBUDDY_CREATE_IMAGE_FILES:-0}"
VMBUDDY_CREATE_SIZE="${VMBUDDY_CREATE_SIZE:-20G}"

show_help()
{
	cat <<EOF
Usage:

	${VMBUDDY_BINARY_NAME}
	${VMBUDDY_BINARY_NAME} [IMAGE...]
	${VMBUDDY_BINARY_NAME} --cpu 8 --ram 16G /path/to/image
	${VMBUDDY_BINARY_NAME} --accel native-drm /path/to/image

Options:

	--architecture/--arch:		Architecture to use when running QEMU (enables software emulation) (default: ${QEMU_RUNNER_ARCHITECTURE})
	--create:			Allocate space for non-existent disk images (default: ${VMBUDDY_CREATE_IMAGE_FILES})
	--create-size:			Size for newly create disk images (default: ${VMBUDDY_CREATE_SIZE})
	--volume/-v:			Path to folder to be shared to the virtual machine (via 9p), can be specified multiple times. (format: source:mount_tag, if no tag is specified the folder name with be the tag) (default: none)
	--port/-p:			Ports to be shared from/to the guest from/to the host, can be specified multiple times. (format: host_port:guest_port, if no guest port is specified it'll be the same as the host's) (default: none)
	--no-network:			Run VM without a network connection (default: false)
	--binary/-b:			QEMU binary to be used (default: ${QEMU_RUNNER_BINARY})
	--uefi-binary/-u:		QEMU UEFI binary to be used (i.e.: /path/to/edk2)
	--machine-type/--machine/-m:	Firmware used to boot the virtual machine (uefi/bios) (default: ${QEMU_RUNNER_MACHINE_TYPE})
	--acceleration-type/--accel/-a:	Method for GPU acceleration on the virtual machine (native-drm/venus/virgl/none) (default: ${QEMU_RUNNER_ACCELERATION_TYPE})
	--display/-d:			QEMU display type (sdl/gtk/console/none) (default: ${QEMU_RUNNER_DISPLAY_TYPE})
	--ram/-r:			RAM to be allocated to the virtual machine (i.e. 8G, 400M) (default: ${QEMU_RUNNER_RAM})
	--cpu/-c:			Virtual CPUs to be allocated to the virtual machine (i.e. 8) (default: ${QEMU_RUNNER_CPUS})
	--audio-type/--audio:		Type of audio device to be allocated to the VM (pipewire/pulseaudio/ich9/none) (default: ${QEMU_RUNNER_AUDIO_TYPE})
	--nvram:			Path to NVRAM to store Secure Boot variables (default: "${QEMU_RUNNER_SECURE_BOOT_NVRAM_FILE}")
	--vars-file:			Vars file to use as a template for NVRAM for Secure Boot (default: "${QEMU_RUNNER_SECURE_BOOT_VARS_FILE}")
	--overwrite-nvram:			Reset NVRAM state (default: false)
	--dry-run:			Only print the QEMU command generated (default: false)
	--flatpak/-f:			Run with QEMU flatpak (default: false)
	--no-vsock:			Launch without VSock integration (default: false)
	--no-secure-boot:			Launch without UEFI Secure Boot (default: false)
	--vsock-cid:			ID for vsock socket (default: random number) (default: ${QEMU_RUNNER_VSOCK_CID})
	--no-tpm:			Launch without TPM2 software emulation (default: false)
	--no-sandbox:			Launch without QEMU sandboxing capabilities (default: false)
	--tpm-swtpm-binary:		Binary to be used for swtpm (default: ${QEMU_RUNNER_SWTPM_BINARY})
	--tpm-swtpm-setup-binary:	Binary to be used for swtpm_setup (default: ${QEMU_RUNNER_SWTPM_SETUP_BINARY})
	--tpm-state-dir:		Directory to be used to store TPM2 state (default: ${QEMU_RUNNER_TPM_STATE_DIR})
	--verbose/--debug:		Show more verbosity (default: false)
	--help/-h:			Show this help
EOF
}

while :; do
  case $1 in
    -f | --flatpak)
      shift
      QEMU_RUNNER_BINARY="flatpak run --command=qemu-system-${QEMU_RUNNER_ARCHITECTURE} org.virt_manager.virt-manager"
      QEMU_RUNNER_CP_COMMAND="flatpak run --command=cp org.virt_manager.virt-manager"
      QEMU_RUNNER_SECURE_BOOT_VARS_FILE="/app/lib/extensions/Qemu/share/qemu/edk2-${QEMU_RUNNER_ARCHITECTURE//x86_64/i386}-vars.fd"
      CODE_SUFFIX="code"
      if [ "${QEMU_RUNNER_SECURE_BOOT}" == 1 ] ; then
        CODE_SUFFIX="secure-code"
      fi
      QEMU_RUNNER_UEFI_BINARY="/app/lib/extensions/Qemu/share/qemu/edk2-${QEMU_RUNNER_ARCHITECTURE}-${CODE_SUFFIX}.fd"
      ;;
    --no-tpm)
      shift
      QEMU_RUNNER_TPM2="0"
      ;;
    --no-secure-boot)
      shift
      QEMU_RUNNER_SECURE_BOOT="0"
      ;;
    --no-network)
      shift
      QEMU_RUNNER_NETWORK="0"
      ;;
    --no-sandbox)
      shift
      QEMU_RUNNER_SANDBOX="0"
      ;;
    --no-vsock)
      shift
      QEMU_RUNNER_VSOCK="0"
      ;;
    --nvram)
      if [ -n "$2" ]; then
        QEMU_RUNNER_SECURE_BOOT_NVRAM_FILE="${2}"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    --overwrite-nvram)
      shift
      QEMU_RUNNER_OVERWRITE_NVRAM="1"
      ;;
    --vars-file)
      if [ -n "$2" ]; then
        QEMU_RUNNER_SECURE_BOOT_VARS_FILE="${2}"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    --tpm-swtpm-binary)
      if [ -n "$2" ]; then
        QEMU_RUNNER_SWTPM_BINARY="${2}"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    --arch | --architecture)
      if [ -n "$2" ]; then
        invalid_args_check "${2}" "x86" "x86_64" "aarch64" # No support for anything else currently
        QEMU_RUNNER_ARCHITECTURE="${2}"
        QEMU_RUNNER_BINARY="$(system_or_fallback "qemu-system-${QEMU_RUNNER_ARCHITECTURE}" "flatpak run --command=qemu-system-${QEMU_RUNNER_ARCHITECTURE} org.virt_manager.virt-manager")"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    --tpm-swtpm-setup-binary)
      if [ -n "$2" ]; then
        QEMU_RUNNER_SWTPM_SETUP_BINARY="${2}"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    --vsock-cid)
      if [ -n "$2" ]; then
        QEMU_RUNNER_VSOCK_CID="${2}"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    --create)
      shift
      VMBUDDY_CREATE_IMAGE_FILES="1"
      ;;
    --create-size)
      if [ -n "$2" ]; then
        VMBUDDY_CREATE_SIZE="${2}"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    --tpm-state-dir)
      if [ -n "$2" ]; then
        QEMU_RUNNER_TPM_STATE_DIR="${2}"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    -b | --binary)
      if [ -n "$2" ]; then
        QEMU_RUNNER_BINARY="${2}"
        [ ! -e "$2" ] && printf >&2 "%s" "Warning: QEMU binary not found in filesystem"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    -u | --uefi | --uefi-binary)
      if [ -n "$2" ]; then
        QEMU_RUNNER_UEFI_BINARY="${2}"
        [ ! -e "$2" ] && printf >&2 "%s" "Warning: UEFI binary not found in filesystem"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    -m | --machine | --machine-type)
      if [ -n "$2" ]; then
        QEMU_RUNNER_MACHINE_TYPE="${2}"
        invalid_args_check "${2}" "bios" "uefi"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    --audio | --audio-type)
      if [ -n "$2" ]; then
        QEMU_RUNNER_AUDIO_TYPE="${2}"
        invalid_args_check "${2}" "pipewire" "pulseaudio" "ich9" "none"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    -a | --accel | --acceleration-type)
      if [ -n "$2" ]; then
        QEMU_RUNNER_ACCELERATION_TYPE="${2}"
        invalid_args_check "${2}" "native-drm" "virgl" "venus" "none"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    -d | --display)
      if [ -n "$2" ]; then
        QEMU_RUNNER_DISPLAY_TYPE="${2}"
        invalid_args_check "${2}" "sdl" "gtk" "console" "none"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    -r | --ram)
      if [ -n "$2" ]; then
        QEMU_RUNNER_RAM="${2}"
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    -c | --cpu)
      if [ -n "$2" ]; then
        QEMU_RUNNER_CPUS="${2}"
        [ "${QEMU_RUNNER_CPUS}" == 0 ] && invalid_args_die
        shift
        shift
      else
        invalid_args_die
      fi
      ;;
    -h | --help)
      show_help
      exit 0
      ;;
    --dry-run)
      shift
      QEMU_RUNNER_DRY_RUN="1"
      ;;
    --verbose | --debug)
      set -x
      shift
      ;;
    -v | --volume)
      if [ -n "$2" ]; then
        QEMU_RUNNER_VOLUMES+=("$2")
        shift
        shift
      else
      	break
      fi
      ;;
    -p | --port)
      if [ -n "$2" ]; then
        QEMU_RUNNER_PORTS+=("$2")
        shift
        shift
      else
      	break
      fi
      ;;
  	--)
      shift
      QEMU_EXTRA_ARGS="$*"
      break
      ;;
    -*)
      printf >&2 "ERROR: Invalid flag '%s'\n\n" "$1"
      show_help
      exit 1
      ;;
    *)
      if [ -n "$1" ]; then
        QEMU_RUNNER_IMAGE_FILES+=("$1")
        shift
      else
      	break
      fi
      ;;
  esac
done


# We want to use flathub whenever possible, but if the system stack is available then use that
if [ "${VMBUDDY_AUTODETECT_QEMU}" == "1" ] && command -v "qemu-system-${QEMU_RUNNER_ARCHITECTURE}" &>/dev/null && [ "${QEMU_RUNNER_UEFI_BINARY}" == "" ]; then
  [ -e "/usr/share/edk2/ovmf/OVMF_CODE_4M.qcow2" ] && QEMU_RUNNER_UEFI_BINARY="/usr/share/edk2/ovmf/OVMF_CODE_4M.qcow2"
  [ -e "/usr/share/OVMF/OVMF_CODE_4M.fd" ] && QEMU_RUNNER_UEFI_BINARY="/usr/share/OVMF/OVMF_CODE_4M.fd"  
  QEMU_RUNNER_SECURE_BOOT_VARS_FILE="/usr/share/OVMF/OVMF_VARS_4M.ms.fd"
  QEMU_RUNNER_CP_COMMAND="cp"
else
  CODE_SUFFIX="code"
  if [ "${QEMU_RUNNER_SECURE_BOOT}" == 1 ] ; then
    CODE_SUFFIX="secure-code"
  fi
  QEMU_RUNNER_CP_COMMAND="flatpak run --command=cp org.virt_manager.virt-manager"
  QEMU_RUNNER_SECURE_BOOT_VARS_FILE="/app/lib/extensions/Qemu/share/qemu/edk2-${QEMU_RUNNER_ARCHITECTURE//x86_64/i386}-vars.fd"
  QEMU_RUNNER_UEFI_BINARY="/app/lib/extensions/Qemu/share/qemu/edk2-${QEMU_RUNNER_ARCHITECTURE}-${CODE_SUFFIX}.fd"
fi

if [ "${QEMU_RUNNER_DRY_RUN}" == "1" ] ; then
  DRY_RUN_ARGUMENTS=("echo")
fi

if [ "${VMBUDDY_CREATE_IMAGE_FILES}" == "1" ] ; then  
  for IMAGE_FILE in "${QEMU_RUNNER_IMAGE_FILES[@]}" ; do
    FILETYPE="${IMAGE_FILE##*.}"
    FILETYPE="${FILETYPE//img/raw}"
    if [ ! -e "${IMAGE_FILE}" ] && [ "${FILETYPE}" == "raw" ] ; then
       ${DRY_RUN_ARGUMENTS} fallocate -l "${VMBUDDY_CREATE_SIZE}" "${IMAGE_FILE}"
    fi
  done
fi

VOLUMES_ARGUMENTS=()
for VOLUME_STATEMENT in "${QEMU_RUNNER_VOLUMES[@]}" ; do
  VOLUME_FOLDER="$(cut -f1 -d: <<< "${VOLUME_STATEMENT}")"
  VOLUME_TAG="$(cut -f2 -d: <<< "${VOLUME_STATEMENT}")"

  if [ "${VOLUME_TAG}" == "${VOLUME_STATEMENT}" ] ; then
    VOLUME_TAG="$(basename "${VOLUME_FOLDER}")"
  fi
  
  VOLUMES_ARGUMENTS+=(
    "-virtfs" "local,path=${VOLUME_FOLDER},mount_tag=${VOLUME_TAG},security_model=mapped-xattr"
  )
done

NETWORK_ARGUMENTS=( "-nic" "none" )
if [ "${QEMU_RUNNER_NETWORK}" == "1" ] ; then
  NETWORK_ARGUMENTS=(
    "-net" "nic,model=virtio-net-pci"
  )

  for PORT_STATEMENT in "${QEMU_RUNNER_PORTS[@]}" ; do
    PORT_HOST="$(cut -f1 -d: <<< "${PORT_STATEMENT}")"
    PORT_GUEST="$(cut -f2 -d: <<< "${PORT_STATEMENT}")"

    if [ "${PORT_GUEST}" == "${PORT_STATEMENT}" ] ; then
      PORT_GUEST="${PORT_HOST}"
    fi

    PORTS_STRING="${PORTS_STRING},hostfwd=tcp::${PORT_HOST}-:${PORT_GUEST}"
    PORTS_STRING="${PORTS_STRING},hostfwd=udp::${PORT_HOST}-:${PORT_GUEST}"
  done
  NETWORK_ARGUMENTS+=( "-net" "user${PORTS_STRING}")
fi 



if [ "${QEMU_RUNNER_DISPLAY_TYPE}" == "console" ] ; then
  if [ "${QEMU_RUNNER_ACCELERATION_TYPE}" != "none" ]  ; then
    printf "%s\n" "INFO: Disabling video acceleration because display mode is console"
    QEMU_RUNNER_ACCELERATION_TYPE="none"
  fi
  if [ "${QEMU_RUNNER_AUDIO_TYPE}" != "none" ]  ; then
    printf "%s\n" "INFO: Disabling audio output because display mode is console"
    QEMU_RUNNER_AUDIO_TYPE="none"
  fi

  DISPLAY_ARGUMENTS=(
    "-nographic"
    "-nodefaults"
    "-chardev" "stdio,mux=on,id=console,signal=off"
    "-device" "virtio-serial-pci,id=vmbuddy-virtio-serial-pci"
    "-device" "virtconsole,chardev=console"
    "-mon" "console"
  )
fi 

##

QEMU_DISPLAY_STRING=""
if [ "${QEMU_RUNNER_DISPLAY_TYPE}" == "gtk" ] ; then
  QEMU_DISPLAY_STRING="gtk,show-tabs=on,show-menubar=on,window-close=on,show-cursor=off"
fi 

if [ "${QEMU_RUNNER_DISPLAY_TYPE}" == "sdl" ] ; then
  QEMU_DISPLAY_STRING="sdl,window-close=on,show-cursor=off"
fi 

if [ "${QEMU_RUNNER_ACCELERATION_TYPE}" == "" ] || [ -z "${QEMU_RUNNER_ACCELERATION_TYPE}" ] ; then
  DISPLAY_ARGUMENTS=("-display" "${QEMU_RUNNER_DISPLAY_TYPE:-gtk}")
fi


if [ "${QEMU_RUNNER_ACCELERATION_TYPE}" == "none" ] && [ "${QEMU_RUNNER_DISPLAY_TYPE}" != "console" ]; then
  DISPLAY_ARGUMENTS+=(
    "-device" "virtio-gpu-pci"
  )
fi

if [ "${QEMU_RUNNER_ACCELERATION_TYPE}" == "virgl" ] ; then
  VIRGL_ARGUMENTS=(
    "-vga" "virtio"
    "-display" "${QEMU_DISPLAY_STRING},gl=on"
  )
fi

SANDBOX_ARGUMENTS=()
if [ "${QEMU_RUNNER_SANDBOX}" == "1" ] ; then
  SANDBOX_ARGUMENTS=(
    "-sandbox" "on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny"
  )
  if [ "${QEMU_RUNNER_ACCELERATION_TYPE}" == "venus" ] || [ "${QEMU_RUNNER_ACCELERATION_TYPE}" == "native-drm" ] ; then
    VENUS_ARGUMENTS=(
      "-display" "${QEMU_DISPLAY_STRING},gl=on"
      "-object" "memory-backend-memfd,id=mem1,size=${QEMU_RUNNER_RAM}"
      "-machine" "memory-backend=mem1"
      "-vga" "none"
    )
  
    if [ "${QEMU_RUNNER_ACCELERATION_TYPE}" == "venus" ] ; then
      VENUS_ARGUMENTS+=("-device" "virtio-vga-gl,hostmem=${QEMU_RUNNER_RAM},blob=true,venus=true")
    else
      VENUS_ARGUMENTS+=("-device" "virtio-vga-gl,drm_native_context=on,hostmem=${QEMU_RUNNER_RAM},blob=true,venus=true")
    fi
  
    SANDBOX_ARGUMENTS=()
  fi
fi

## NEED TO IMPLEMENT

if [ "${QEMU_RUNNER_TPM2}" == "1" ] ; then
  pkill swtpm || true
  pkill swtpm_setup || true

  mkdir -p "${QEMU_RUNNER_TPM_STATE_DIR}"
  SWTPM_ARGS=(
    "--tpmstate" "${QEMU_RUNNER_TPM_STATE_DIR}"
    "--create-ek-cert"
    "--create-platform-cert"
    "--create-spk"
    "--tpm2"
    "--create-config-files"
    "overwrite"
  )
  if ! ${QEMU_RUNNER_SWTPM_SETUP_BINARY} "${SWTPM_ARGS[@]}" >/dev/null \
; then
    echo "Failed setting up TPM state, setting to temporary directory."
    QEMU_RUNNER_TPM_STATE_DIR="$(mktemp -d)"
    ${DRY_RUN_ARGUMENTS} ${QEMU_RUNNER_SWTPM_SETUP_BINARY} "${SWTPM_ARGS[@]}" >/dev/null
  fi

  ${DRY_RUN_ARGUMENTS} ${QEMU_RUNNER_SWTPM_BINARY} socket --tpmstate "dir=${QEMU_RUNNER_TPM_STATE_DIR}" \
    --ctrl type=unixio,path="${QEMU_RUNNER_TPM_STATE_DIR}/swtpm-sock" \
    --tpm2 \
    --log level=20 &>/dev/null &

  TPM2_ARGUMENTS=(
    "-chardev" "socket,id=chrtpm,path=${QEMU_RUNNER_TPM_STATE_DIR}/swtpm-sock"
    "-tpmdev" "emulator,id=tpm0,chardev=chrtpm"
    "-device" "tpm-tis,tpmdev=tpm0"
  )
fi

##

if [ -n "${QEMU_RUNNER_IMAGE_FILES[*]}" ] ; then
  IMAGE_FILE_ARGUMENTS=(
    "-device" "virtio-scsi-pci,id=scsi"
  )
  HD_NUMBER=1
  HAS_ISO=0
  for IMAGE_FILE in "${QEMU_RUNNER_IMAGE_FILES[@]}" ; do
    FILETYPE="${IMAGE_FILE##*.}"
    FILETYPE="${FILETYPE//img/raw}"
    if [ "${FILETYPE}" == "iso" ]; then
      HAS_ISO=1
      IMAGE_FILE_ARGUMENTS+=(
       "-drive" "media=cdrom,file=${IMAGE_FILE},readonly=on" 
      )
      continue
    fi

    FILETYPE="${IMAGE_FILE##*.}"
    FILETYPE="${FILETYPE//img/raw}"
    IMAGE_FILE_ARGUMENTS+=(
      "-device" "scsi-hd,drive=hd${HD_NUMBER}"
      "-drive" "if=none,id=hd${HD_NUMBER},media=disk,snapshot=off,format=${FILETYPE},discard=unmap,file.driver=file,file.filename=${IMAGE_FILE},cache.direct=yes,cache.no-flush=yes"
    )
    HD_NUMBER=$(( HD_NUMBER + 1))
  done
  if [ "${HAS_ISO}" == 1 ] ; then
    IMAGE_FILE_ARGUMENTS+=(
      "-boot" "d"
    )
  fi 
fi

##

if [ "${QEMU_RUNNER_AUDIO_TYPE}" == "ich9" ] ; then
  AUDIO_ARGUMENTS=(
    "-device" "ich9-intel-hda,id=sound0,bus=pcie.0,addr=0x1b"
    "-device" "hda-duplex,id=sound0-codec0,bus=sound0.0,cad=0"
    "-global" "ICH9-LPC.disable_s3=1"
    "-global" "ICH9-LPC.disable_s4=1"
    "-global" "ICH9-LPC.noreboot=off"
  )
fi

if [ "${QEMU_RUNNER_AUDIO_TYPE}" == "pipewire" ] ; then
  AUDIO_ARGUMENTS=(
    "-audio" "driver=pipewire,id=snd0,model=virtio"
  )
fi

if [ "${QEMU_RUNNER_AUDIO_TYPE}" == "pulseaudio" ] ; then
  AUDIO_ARGUMENTS=(
    "-audio" "driver=pa,model=virtio,server=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/pulse/native"
  )
fi

##

if [ "${QEMU_RUNNER_ARCHITECTURE}" != "$(uname -m)" ] ; then
  MACHINE_ARGUMENTS=(
    "-machine" "virt,accel=tcg,usb=off,virtualization=true,secure=true"
  )
else
  NATIVE_ARCHITECTURE_ARGUMENTS=(
    "-cpu" "host"
    "-rtc" "base=utc,driftfix=slew"
    "-enable-kvm"
  )
fi

##

if [[ "${QEMU_RUNNER_ARCHITECTURE}" =~ "x86" ]] ; then
  MACHINE_ARGUMENTS=(
    "-machine" "q35,accel=kvm:tcg,smm=on,hpet=off"
  )
fi

if [ "${QEMU_RUNNER_MACHINE_TYPE}" == "uefi" ] ; then
  MACHINE_ARGUMENTS+=(
    "-drive" "if=pflash,format=raw,readonly=on,file=${QEMU_RUNNER_UEFI_BINARY}"
    "-global" "driver=cfi.pflash01,property=secure,value=on"
  )

  if [ "${QEMU_RUNNER_SECURE_BOOT}" == "1" ] ; then
    if [ "${QEMU_RUNNER_OVERWRITE_NVRAM}" == "1" ] || [ ! -e "${QEMU_RUNNER_SECURE_BOOT_NVRAM_FILE}" ]; then
      rm "${QEMU_RUNNER_SECURE_BOOT_NVRAM_FILE}" || true &>/dev/null
      ${QEMU_RUNNER_CP_COMMAND} -f "${QEMU_RUNNER_SECURE_BOOT_VARS_FILE}" "${QEMU_RUNNER_SECURE_BOOT_NVRAM_FILE}"
    fi
    MACHINE_ARGUMENTS+=(
      "-drive" "if=pflash,format=raw,file=${QEMU_RUNNER_SECURE_BOOT_NVRAM_FILE}"
    )
  fi

fi
##

if [ "${QEMU_RUNNER_VSOCK}" == "1" ] ; then 
  VSOCK_ARGUMENTS=("-device" "vhost-vsock-pci,guest-cid=${QEMU_RUNNER_VSOCK_CID}")
  echo "INFO: VSock exposed at ssh vsock%${QEMU_RUNNER_VSOCK_CID}"
fi

exec ${DRY_RUN_ARGUMENTS} ${QEMU_RUNNER_BINARY} \
  -device driver=qemu-xhci \
  -usb -device usb-tablet \
  -m "${QEMU_RUNNER_RAM}" \
  -smp "${QEMU_RUNNER_CPUS}" \
  -object rng-random,filename=/dev/urandom,id=rng0 \
  -device virtio-rng-pci,rng=rng0,id=rng-device0 \
  -device virtio-balloon,free-page-reporting=on \
  "${NATIVE_ARCHITECTURE_ARGUMENTS[@]}" \
  "${VOLUMES_ARGUMENTS[@]}" \
  "${NETWORK_ARGUMENTS[@]}" \
  "${VSOCK_ARGUMENTS[@]}" \
  "${TPM2_ARGUMENTS[@]}" \
  "${AUDIO_ARGUMENTS[@]}" \
  "${MACHINE_ARGUMENTS[@]}" \
  "${DISPLAY_ARGUMENTS[@]}" \
  "${VIRGL_ARGUMENTS[@]}" \
  "${VENUS_ARGUMENTS[@]}" \
  "${IMAGE_FILE_ARGUMENTS[@]}" \
  "${SANDBOX_ARGUMENTS[@]}" \
  ${QEMU_EXTRA_ARGS}
