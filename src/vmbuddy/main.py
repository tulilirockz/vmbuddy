from argparse import ArgumentParser
from dataclasses import dataclass
from enum import StrEnum, auto
from pathlib import Path
from subprocess import CalledProcessError
from typing import Any, Final
import argparse
import importlib.metadata
import json
import logging
import math
import multiprocessing
import os
import platform
import pwd
import random
import re
import signal
import subprocess
import sys
import time

SUCCESSFUL_EXIT: Final[int] = 0
FAILURE_EXIT: Final[int] = 1
PROGRAM_NAME: Final[str] = "vmbuddy"


@dataclass
class Volume:
    path: Path
    tag: str


@dataclass
class FlatpakInstance:
    instance: str
    pid: str
    application: str
    runtime: str

    @staticmethod
    def from_dict(dict_raw: dict[str, str]) -> FlatpakInstance:
        return FlatpakInstance(**dict_raw)

    @staticmethod
    def from_list(list_raw: list[dict[str, str]]) -> list[FlatpakInstance]:
        return list(map(FlatpakInstance.from_dict, list_raw))


@dataclass
class Port:
    host: int
    guest: int


class SupportedAudio(StrEnum):
    PIPEWIRE = auto()
    PULSEAUDIO = auto()
    ICH9 = auto()
    NONE = auto()


def default_audio() -> SupportedAudio:
    runtime_dir = Path(
        os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    )

    if len(list(runtime_dir.glob("pipewire-*"))) != 0:
        return SupportedAudio.PIPEWIRE

    if runtime_dir.joinpath("pulse/native"):
        return SupportedAudio.PULSEAUDIO

    return SupportedAudio.ICH9


def find_executable(pathvar: str, binary_name: str) -> Path | None:
    for path in pathvar.split(":"):
        target_path = Path(path).joinpath(binary_name)
        if target_path.exists():
            return target_path
    return None


def paired_volume(arguments: str) -> Volume:
    split = arguments.split(":")

    try:
        filepath = Path(split[0])
    except IndexError as e:
        e.add_note(f"Failed parsing definition, invalid value at {split}")
        raise e

    try:
        filetag = split[1]
    except IndexError:
        filetag = filepath.name

    return Volume(filepath, filetag)


def paired_port(arguments: str) -> Port:
    split = arguments.split(":")

    try:
        host = int(split[0])
    except IndexError as e:
        e.add_note(f"Failed parsing definition, invalid value at {split}")
        raise e

    try:
        guest = int(split[1])
    except IndexError:
        guest = host

    return Port(host, guest)


class SupportedArchitectures(StrEnum):
    X86_64 = auto()
    AARCH64 = auto()


class SupportedLogging(StrEnum):
    DEBUG = auto()
    WARNING = auto()
    WARN = auto()
    ERROR = auto()
    FATAL = auto()
    INFO = auto()

    def to_logging(self) -> int:
        return {
            SupportedLogging.DEBUG: logging.DEBUG,
            SupportedLogging.WARNING: logging.WARNING,
            SupportedLogging.WARN: logging.WARN,
            SupportedLogging.ERROR: logging.ERROR,
            SupportedLogging.FATAL: logging.FATAL,
            SupportedLogging.INFO: logging.INFO,
        }.get(self, logging.INFO)


def run_with_log(
    logger: logging.Logger, command: list[str], wait: bool = True
) -> subprocess.Popen[bytes]:
    logger.debug(f"Executing command {command}")
    ret = subprocess.Popen(command)
    if wait:
        _ = ret.wait()
    if ret.returncode != 0:
        logger.error(f"Failed executing command {command}")
        raise subprocess.CalledProcessError(ret.returncode, command)
    return ret


class SupportedMachines(StrEnum):
    UEFI = auto()
    BIOS = auto()
    VIRT = auto()


class SupportedAcceleration(StrEnum):
    NATIVE_DRM = auto()
    VENUS = auto()
    VIRGL = auto()
    NONE = auto()


class SupportedDisplay(StrEnum):
    SDL = auto()
    GTK = auto()
    CONSOLE = auto()
    NONE = auto()


@dataclass
class VMConfig:
    target_images: list[Path]
    architecture: SupportedArchitectures
    create: bool
    create_size: int
    volumes: list[Volume] | None
    ports: list[Port] | None
    network: bool
    qemu_binary: Path
    uefi_binary: Path
    machine: SupportedMachines
    acceleration: SupportedAcceleration
    display: SupportedDisplay
    ram: str
    cpu: int
    audio: SupportedAudio
    state_dir: Path
    nvram: Path
    nvram_vars: Path
    overwrite_nvram: bool
    overwrite_tpm: bool
    dry_run: bool
    flatpak: bool
    vsock: bool
    secure_boot: bool
    vsock_cid: int | None
    log_level: SupportedLogging
    tpm: bool
    sandbox: bool
    tpm_swtpm_binary: Path
    tpm_swtpm_setup_binary: Path
    tpm_state_dir: Path
    show_version: bool
    ssh_vsock: bool
    ssh_user: str
    ssh_tries: int
    detach: bool

    def __init__(self, dictionary: dict[str, Any]):
        for k, v in dictionary.items():
            setattr(self, k.lower(), v)

    def handle_console(self):
        if not self.display == SupportedDisplay.CONSOLE:
            return
        self.acceleration = SupportedAcceleration.NONE
        self.audio = SupportedAudio.NONE

    def handle_accel(self):
        if (
            self.acceleration == SupportedAcceleration.VENUS
            or self.acceleration == SupportedAcceleration.NATIVE_DRM
        ):
            self.sandbox = False

    def handle_flatpak(
        self, uefi_vars_default: Any = None, vars_file_default: Any = None
    ):
        if not self.flatpak:
            return
        self.qemu_binary = Path(
            f"flatpak run --command=/app/lib/extensions/bin/qemu-system-{self.architecture} org.virt_manager.virt-manager"
        )
        self.tpm_swtpm_binary = Path(
            "flatpak run --command=/app/lib/extensions/bin/swtpm org.virt_manager.virt-manager"
        )
        self.tpm_swtpm_setup_binary = Path(
            "flatpak run --command=/app/lib/extensions/bin/swtpm_setup org.virt_manager.virt-manager"
        )
        if str(self.uefi_binary) == str(uefi_vars_default):
            self.uefi_binary = Path(
                f"/app/lib/extensions/Qemu/share/qemu/edk2-{self.architecture}-{'secure-code' if self.secure_boot else 'code'}.fd"
            )
        if str(self.nvram_vars) == str(vars_file_default):
            self.nvram_vars = Path(
                f"/app/lib/extensions/Qemu/share/qemu/edk2-{self.architecture.replace('x86_64', 'i386')}-vars.fd"
            )


def strtobool(string: str | None) -> bool:
    if string == None:
        return False
    return {"true": True, "false": False}.get(string.lower(), False)


def build_qemu_command(logger: logging.Logger, vmconf: VMConfig) -> list[str]:
    final_command: list[str] = []
    final_command.extend(str(vmconf.qemu_binary).split(" "))

    if vmconf.volumes:
        for volume in vmconf.volumes:
            final_command.extend(
                [
                    "-virtfs",
                    f"local,path={volume.path},mount_tag={volume.tag},security_model=mapped-xattr",
                ]
            )

    if vmconf.network:
        final_command.extend(["-net", "nic,model=virtio-net-pci"])
        network_user = "user"
        if vmconf.ports:
            for port in vmconf.ports:
                for protocol in "udp", "tcp":
                    network_user += (
                        f",hostfwd={protocol}::{port.host}-:{port.guest}"
                    )
        final_command.extend(["-net", network_user])
    else:
        final_command.extend(["-nic", "none"])

    display_string: str = ""
    match vmconf.display:
        case SupportedDisplay.CONSOLE:
            final_command.extend(
                [
                    "-nographic",
                    "-nodefaults",
                    "-chardev",
                    "stdio,mux=on,id=console,signal=off",
                    "-device",
                    "virtio-serial-pci,id=vmbuddy-virtio-serial-pci",
                    "-device",
                    "virtconsole,chardev=console",
                    "-mon",
                    "console",
                ]
            )
        case SupportedDisplay.GTK:
            display_string = "gtk,show-tabs=on,show-menubar=on,window-close=on,show-cursor=off"
        case SupportedDisplay.SDL:
            display_string = "sdl,window-close=on,show-cursor=off"
        case _:
            final_command.extend(["-display", "gtk"])

    if (
        vmconf.acceleration == SupportedAcceleration.NONE
        and vmconf.display != SupportedDisplay.CONSOLE
    ):
        final_command.extend(["-device", "virtio-gpu-pci"])

    if vmconf.acceleration != SupportedAcceleration.NONE:
        accel_string = ""
        if vmconf.acceleration == SupportedAcceleration.VENUS:
            accel_string = ",venus=true"
        if vmconf.acceleration == SupportedAcceleration.NATIVE_DRM:
            accel_string = ",venus=true,drm_native_context=on"

        # Really obnoxious way of handling the `4G` -> `4` / `G` case
        p = re.compile(r"\d+")
        found_digits: list[str] = p.findall(vmconf.ram)
        ram_value = int(found_digits[0])

        hostmem = vmconf.ram
        if ram_value > 8 and vmconf.ram.replace(str(ram_value), "") == "G":
            hostmem = "8G"

        final_command.extend(
            [
                "-object",
                f"memory-backend-memfd,id=mem1,size={hostmem}",
                "-machine",
                "memory-backend=mem1",
            ]
        )

        final_command.extend(
            [
                "-device",
                f"virtio-vga-gl,hostmem={hostmem},blob=true{accel_string}",
                "-display",
                f"{display_string},gl=on",
                "-vga",
                "none",
            ]
        )

    if vmconf.sandbox:
        final_command.extend(
            [
                "-sandbox",
                "on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny",
            ]
        )

    final_command.extend(["-device", "virtio-scsi-pci,id=scsi"])
    iso_booting = False
    hd_number = 0
    for image in vmconf.target_images:
        filetype = image.name.split(".")[-1]
        if filetype == "iso":
            iso_booting = True
            final_command.extend(
                ["-drive", f"media=cdrom,file={image},readonly=on"]
            )
            continue
        final_command.extend(
            [
                "-device",
                f"scsi-hd,drive=drive{hd_number}",
                "-drive",
                f"if=none,id=drive{hd_number},media=disk,snapshot=off,format={filetype.replace('img', 'raw')},discard=unmap,file.driver=file,file.filename={image},cache.direct=yes,cache.no-flush=yes",
            ]
        )
        hd_number += 1

    runtime_dir = Path(
        os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    )

    match vmconf.audio:
        case SupportedAudio.PIPEWIRE:
            final_command.extend(
                ["-audio", "driver=pipewire,id=snd0,model=virtio"]
            )
        case SupportedAudio.PULSEAUDIO:
            final_command.extend(
                [
                    "-audio",
                    f"driver=pa,model=virtio,server={runtime_dir.joinpath('pulse/native')}",
                ]
            )
        case SupportedAudio.ICH9:
            final_command.extend(
                [
                    "-device",
                    "ich9-intel-hda,id=sound0,bus=pcie.0,addr=0x1b",
                    "-device",
                    "hda-duplex,id=sound0-codec0,bus=sound0.0,cad=0",
                    "-global",
                    "ICH9-LPC.disable_s3=1",
                    "-global",
                    "ICH9-LPC.disable_s4=1",
                    "-global",
                    "ICH9-LPC.noreboot=off",
                ]
            )
        case _:
            pass

    if vmconf.tpm:
        final_command.extend(
            [
                "-chardev",
                f"socket,id=chrtpm,path={vmconf.tpm_state_dir}/swtpm-sock",
                "-tpmdev",
                "emulator,id=tpm0,chardev=chrtpm",
                "-device",
                "tpm-tis,tpmdev=tpm0",
            ]
        )

    if str(vmconf.architecture) != platform.machine():
        final_command.extend(
            [
                "-machine",
                "virt,accel=tcg,usb=off,virtualization=true,secure=true",
                "-cpu",
                "max",
            ]
        )
    else:
        final_command.extend(
            ["-cpu", "host", "-rtc", "base=utc,driftfix=slew", "-enable-kvm"]
        )
        if vmconf.architecture == SupportedArchitectures.X86_64:
            final_command.extend(
                ["-machine", "q35,accel=kvm:tcg,smm=on,hpet=off"]
            )

    if vmconf.machine == SupportedMachines.UEFI:
        final_command.extend(
            [
                "-drive",
                f"if=pflash,format=raw,readonly=on,file={vmconf.uefi_binary}",
                "-global",
                "driver=cfi.pflash01,property=secure,value=on",
            ]
        )

        copy_command: list[str] = []
        if vmconf.overwrite_nvram or not vmconf.nvram.exists():
            if vmconf.overwrite_nvram:
                vmconf.nvram.unlink()
            if vmconf.flatpak:
                vmconf.nvram.parent.mkdir(parents=True)
                copy_command.extend(
                    "flatpak run --command=cp org.virt_manager.virt-manager".split(
                        " "
                    )
                )
            else:
                copy_command = ["cp"]

            copy_command.extend(
                ["-f", f"{vmconf.nvram_vars}", f"{vmconf.nvram}"]
            )
            _ = run_with_log(logger, copy_command)

        final_command.extend(
            ["-drive", f"if=pflash,format=raw,file={vmconf.nvram}"]
        )

        if vmconf.vsock:
            final_command.extend(
                ["-device", f"vhost-vsock-pci,guest-cid={vmconf.vsock_cid}"]
            )
            logger.info(
                f"VSock exposed. Connect with ssh {vmconf.ssh_user}@vsock%{vmconf.vsock_cid}"
            )

    if iso_booting:
        final_command.extend(["-boot", "d"])

    final_command.extend(
        [
            "-device",
            "driver=qemu-xhci",
            "-usb",
            "-device",
            "usb-tablet",
            "-m",
            f"{vmconf.ram}",
            "-smp",
            f"{vmconf.cpu}",
            "-object",
            "rng-random,filename=/dev/urandom,id=rng0",
            "-device",
            "virtio-rng-pci,rng=rng0,id=rng-device0",
            "-device",
            "virtio-balloon,free-page-reporting=on",
        ]
    )

    return final_command


def main(sysargs: list[str] = sys.argv) -> int:
    parser: ArgumentParser = ArgumentParser(
        prog=PROGRAM_NAME,
        description="Manage virtual machines",
        allow_abbrev=True,
        formatter_class=argparse.ArgumentDefaultsHelpFormatter,
    )
    state_dir: Path = Path(
        os.environ.get("XDG_DATA_HOME", f"{os.environ['HOME']}/.local/share")
    ).joinpath(PROGRAM_NAME)

    get_envvar = lambda x, y=None: os.environ.get(
        f"{PROGRAM_NAME.upper()}_{x}", y
    )

    default_architecture = get_envvar("ARCH", platform.machine())

    _ = parser.add_argument(
        "target_images",
        nargs="+",
        help="Images that will be mounted to the VM",
        default=get_envvar("IMAGES"),
        type=Path,
    )
    _ = parser.add_argument(
        "--architecture",
        help="Target architecture for virtualization",
        choices=list(SupportedArchitectures),
        default=get_envvar("ARCHITECTURE", default_architecture),
        type=SupportedArchitectures,
    )
    _ = parser.add_argument(
        "--create",
        help="Create specified images",
        action="store_true",
        default=strtobool(get_envvar("CREATE_IMAGE")),
    )
    _ = parser.add_argument(
        "--create-size",
        help="Size of images created by --create in GiB",
        type=str,
        default=get_envvar("CREATE_IMAGE_SIZE", "20G"),
    )
    _ = parser.add_argument(
        "--volumes",
        "-v",
        nargs="+",
        help="Volumes to be mounted (same format as podman)",
        type=paired_volume,
        default=get_envvar("VOLUMES"),
    )
    _ = parser.add_argument(
        "--ports",
        "-p",
        nargs="+",
        help="Ports to be forwarded (same format as podman)",
        type=paired_port,
        default=get_envvar("PORTS"),
    )
    _ = parser.add_argument(
        "--no-network",
        help="Disable networking by default",
        action="store_false",
        dest="network",
        default=not strtobool(get_envvar("NETWORK_DISABLE")),
    )
    _ = parser.add_argument(
        "--qemu-binary",
        help="Binary used for executing QEMU hypervisor",
        type=Path,
        default=get_envvar(
            "QEMU_BINARY",
            find_executable(
                os.environ["PATH"], f"qemu-system-{default_architecture}"
            ),
        ),
    )
    uefi_binary_action = parser.add_argument(
        "--uefi-binary",
        help="UEFI binary used for booting",
        type=Path,
        default=get_envvar("UEFI_BINARY", "/usr/share/OVMF/OVMF_CODE_4M.fd"),
    )
    _ = parser.add_argument(
        "--machine",
        "-m",
        help="Type of the machine to be virtualized",
        choices=list(SupportedMachines),
        default=get_envvar(
            "MACHINE_TYPE",
            SupportedMachines.VIRT
            if default_architecture == SupportedArchitectures.AARCH64
            else SupportedMachines.UEFI,
        ),
        type=SupportedMachines,
    )
    _ = parser.add_argument(
        "--acceleration",
        "-a",
        help="Type of graphics acceleration to be used",
        choices=list(SupportedAcceleration),
        default=get_envvar(
            "ACCELERATION_TYPE",
            SupportedAcceleration.NATIVE_DRM
            if default_architecture == platform.machine()
            else SupportedAcceleration.NONE,
        ),
        type=SupportedAcceleration,
    )
    _ = parser.add_argument(
        "--display",
        help="Type of display to render",
        choices=list(SupportedDisplay),
        default=get_envvar("DISPLAY_TYPE", SupportedDisplay.GTK),
        type=SupportedDisplay,
    )
    _ = parser.add_argument(
        "--ram",
        "-r",
        help="RAM to be allocated to the virtual machine",
        type=str,
        default=get_envvar("RAM", "4G"),
    )
    _ = parser.add_argument(
        "--cpu",
        help="Virtual CPUs to be allocated to the virtual machine",
        type=int,
        default=get_envvar("CPUS", math.ceil(multiprocessing.cpu_count() / 2)),
        choices=list(range(multiprocessing.cpu_count() + 1))[1:],
    )
    _ = parser.add_argument(
        "--audio",
        help="Type of audio to be virtualized",
        choices=list(SupportedAudio),
        default=get_envvar("AUDIO_TYPE", default_audio()),
        type=SupportedAudio,
    )
    _ = parser.add_argument(
        "--state-dir",
        help="State directory for storage",
        default=get_envvar("STATE_DIR", state_dir),
    )
    _ = parser.add_argument(
        "--nvram",
        "--nvram-file",
        help="Path to NVRAM to store Secure Boot variables",
        type=Path,
        default=get_envvar("NVRAM_FILE", state_dir.joinpath("nvram.fd")),
    )
    vars_file_action = parser.add_argument(
        "--vars",
        "--vars-file",
        dest="nvram_vars",
        help="Vars file to use as a template for NVRAM for Secure Boot",
        type=Path,
        default=get_envvar(
            "VARS_FILE", Path("/usr/share/OVMF/OVMF_VARS_4M.ms.fd")
        ),
    )
    _ = parser.add_argument(
        "--overwrite-nvram",
        help="Overwrite existing NVRAM",
        action="store_true",
        default=strtobool(get_envvar("OVERWRITE_NVRAM")),
    )
    _ = parser.add_argument(
        "--overwrite-tpm",
        help="Overwrite existing tpm2 state",
        action="store_true",
        default=strtobool(get_envvar("OVERWRITE_TPM")),
    )
    _ = parser.add_argument(
        "--dry-run",
        help="Display finalized QEMU arguments without running",
        action="store_true",
        default=strtobool(get_envvar("DRY_RUN")),
    )
    _ = parser.add_argument(
        "--flatpak",
        "-f",
        help="Run with Flatpak QEMU",
        action="store_true",
        default=strtobool(get_envvar("FLATPAK")),
    )
    _ = parser.add_argument(
        "--no-vsock",
        help="Disable vsock integration",
        action="store_false",
        dest="vsock",
        default=not strtobool(get_envvar("VSOCK_DISABLE")),
    )
    _ = parser.add_argument(
        "--no-secure-boot",
        help="Launch without Secure Boot support",
        action="store_false",
        dest="secure_boot",
        default=not strtobool(get_envvar("SECURE_BOOT_DISABLE")),
    )
    _ = parser.add_argument(
        "--vsock-cid",
        help="ID for VSock socket",
        type=int,
        default=get_envvar("VSOCK_CID", random.randint(10000, 90000)),
    )
    _ = parser.add_argument(
        "--log-level",
        help="Logging level",
        type=SupportedLogging,
        default=get_envvar("LOG_LEVEL", SupportedLogging.INFO),
    )
    _ = parser.add_argument(
        "--no-tpm",
        help="Launch without TPM2 emulation",
        action="store_false",
        dest="tpm",
        default=not strtobool(get_envvar("TPM2_DISABLE")),
    )
    _ = parser.add_argument(
        "--no-sandbox",
        help="Launch without QEMU sandboxing",
        action="store_false",
        dest="sandbox",
        default=not strtobool(get_envvar("SANDBOX_DISABLE")),
    )
    _ = parser.add_argument(
        "--tpm-swtpm-binary",
        help="Binary used for TPM2 emulation",
        type=Path,
        default=get_envvar(
            "TPM2_SWTPM_BINARY", find_executable(os.environ["PATH"], "swtpm")
        ),
    )
    _ = parser.add_argument(
        "--tpm-swtpm-setup-binary",
        help="Binary used for setting up TPM2 emulation",
        type=Path,
        default=get_envvar(
            "TPM2_SWTPM_SETUP",
            find_executable(os.environ["PATH"], "swtpm_setup"),
        ),
    )
    _ = parser.add_argument(
        "--tpm-state-dir",
        help="Path to store TPM2 state",
        type=Path,
        default=get_envvar("TPM2_STATE_DIR", state_dir.joinpath("tpmstate")),
    )
    _ = parser.add_argument(
        "--version",
        dest="show_version",
        help="Display version",
        action="store_true",
        default=strtobool(get_envvar("VERSION")),
    )
    _ = parser.add_argument(
        "--detach",
        "-d",
        help="Disable reaping the QEMU process after executing",
        action="store_true",
        default=strtobool(get_envvar("DETACH")),
    )
    _ = parser.add_argument(
        "--ssh",
        "--ssh-vsock",
        "-s",
        dest="ssh_vsock",
        help="Attempt to initialize connection via SSH to guest's VSock",
        action="store_true",
        default=strtobool(get_envvar("VSOCK")),
    )
    _ = parser.add_argument(
        "--user",
        "--ssh-user",
        "-u",
        dest="ssh_user",
        help="User for SSH VSock connection",
        default=get_envvar("SSH_USER", pwd.getpwuid(os.getuid())[0]),
    )
    _ = parser.add_argument(
        "--ssh-tries",
        help="Number of tries before canceling SSH connection",
        default=get_envvar("SSH_TRIES", 10),
    )

    vmconfig: VMConfig = VMConfig(vars(parser.parse_args(sysargs[1:])))
    if vmconfig.show_version:
        installed_version = "git"
        try:
            installed_version = importlib.metadata.version(PROGRAM_NAME)
        except:
            pass

        print(f"{PROGRAM_NAME}: {installed_version}")
        return SUCCESSFUL_EXIT

    logging.basicConfig(level=vmconfig.log_level.to_logging())
    base_logger = logging.getLogger(__name__)

    vmconfig.handle_flatpak(
        uefi_vars_default=uefi_binary_action.default,
        vars_file_default=vars_file_action.default,
    )
    vmconfig.handle_console()
    vmconfig.handle_accel()

    base_logger.debug("Variable dump initialized")
    vardump = logging.getLogger(f"{__name__}.vardump")

    for key, value in vmconfig.__dict__.items():
        vardump.debug(f"{key}: {value}")

    executor = logging.getLogger(f"{__name__}.executor")
    if vmconfig.create:
        for image in vmconfig.target_images:
            # We don't want to also allocate space for ISOs
            if (
                not image.exists()
                and str(image.resolve()).split(".")[-1] != "iso"
            ):
                try:
                    _ = run_with_log(
                        executor,
                        [
                            "fallocate",
                            "-l",
                            f"{vmconfig.create_size}",
                            f"{image.resolve()}",
                        ],
                    )
                except CalledProcessError:
                    return FAILURE_EXIT

    final_command = build_qemu_command(executor, vmconfig)

    tpm_process = None
    if vmconfig.tpm:
        if not vmconfig.tpm_state_dir.exists():
            vmconfig.tpm_state_dir.mkdir(parents=True)
        tpm_command: list[str] = []
        tpm_command.extend(str(vmconfig.tpm_swtpm_binary).split(" "))
        tpm_command.extend(
            [
                "socket",
                "--tpmstate",
                f"dir={vmconfig.tpm_state_dir}",
                "--tpm2",
                "--ctrl",
                f"type=unixio,path={vmconfig.tpm_state_dir}/swtpm-sock",
            ]
        )
        if vmconfig.dry_run:
            logging.info(tpm_command)
        else:
            tpm_process = subprocess.Popen(tpm_command)

    if vmconfig.dry_run:
        logging.info(final_command)
        return SUCCESSFUL_EXIT

    executor.debug(f"Executing QEMU process {final_command}")
    qemu_process = subprocess.Popen(
        final_command,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE
        if not vmconfig.ssh_vsock
        else subprocess.DEVNULL,
    )

    if not vmconfig.ssh_vsock and not vmconfig.detach:
        try:
            _ = os.waitpid(qemu_process.pid, 0)
            if qemu_process.returncode != 0:
                # This means
                executor.error("QEMU process exited with non-zero exit code")
                executor.error(qemu_process.communicate())
        except KeyboardInterrupt:
            pass
        except ChildProcessError:
            executor.error("QEMU process exited with non-zero exit code")
            executor.error(qemu_process.communicate())

    if vmconfig.ssh_vsock and not vmconfig.dry_run:
        logging.info(
            f"SSH vsock connection requested, attempting to initialize conneciton with virtual machine on vsock. {vmconfig.vsock_cid}"
        )
        seconds = 3
        tries = 0
        while True:
            try:
                seconds = math.ceil(seconds * 1.5)
                try:
                    sshcon = run_with_log(
                        executor,
                        [
                            "ssh",
                            "-q",
                            f"{vmconfig.ssh_user}@vsock%{vmconfig.vsock_cid}",
                        ],
                    )
                    if sshcon.returncode == 0:
                        return SUCCESSFUL_EXIT
                except CalledProcessError:
                    executor.error(
                        f"Retrying SSH connection in {seconds} seconds"
                    )
                time.sleep(seconds)
                tries += 1
                if tries == vmconfig.ssh_tries:
                    logging.debug(
                        f"Stopping backoff after {vmconfig.ssh_tries} tries"
                    )
                    break
            except KeyboardInterrupt:
                break

    if not vmconfig.detach:
        tpm_process_pid = 0
        if vmconfig.tpm and tpm_process:
            tpm_process_pid = tpm_process.pid
            tpm_process.kill()
        if vmconfig.flatpak:
            instances_raw: list[dict[str, str]] = json.loads(
                subprocess.run(
                    ["flatpak", "ps", "--json"], capture_output=True
                ).stdout
            )

            instances = FlatpakInstance.from_list(instances_raw)
            for instance in instances:
                if (
                    int(instance.pid) == qemu_process.pid
                    or int(instance.pid) == tpm_process_pid
                ):
                    _ = run_with_log(
                        executor, ["flatpak", "kill", f"{instance.instance}"]
                    )
            return SUCCESSFUL_EXIT
        qemu_process.kill()

    return SUCCESSFUL_EXIT
