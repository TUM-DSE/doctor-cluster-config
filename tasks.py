#!/usr/bin/env python3

import json
import os
import random
import re
import shlex
import shutil
import string
import subprocess
import sys
import tempfile
from datetime import datetime
from pathlib import Path
from typing import IO, Any, Callable, List

from deploykit import DeployGroup, DeployHost, HostKeyCheck
from invoke import task

ROOT = Path(__file__).parent.resolve()
os.chdir(ROOT)


def get_hosts(hosts: str) -> List[DeployHost]:
    return [DeployHost(h, user="root") for h in hosts.split(",")]


def deploy_nixos(hosts: List[DeployHost]) -> None:
    """
    Deploy to all hosts in parallel
    """
    g = DeployGroup(hosts)

    res = subprocess.run(
        ["nix", "flake", "metadata", "--json"],
        check=True,
        text=True,
        stdout=subprocess.PIPE,
    )
    data = json.loads(res.stdout)
    path = data["path"]

    def deploy(h: DeployHost) -> None:
        target = f"{h.user or 'root'}@{h.host}"
        flake_path = h.meta.get("flake_path", "/etc/nixos")
        h.run_local(
            f"rsync --checksum -vaF --delete -e ssh {path}/ {target}:{flake_path}"
        )

        flake_attr = h.meta.get("flake_attr")
        if flake_attr:
            flake_path += "#" + flake_attr
        cmd = [
            "nixos-rebuild",
            "switch",
            "--fast",
            "--option",
            "accept-flake-config",
            "true",
            "--flake",
            flake_path,
            "--option",
            "keep-going",
            "true",
        ]
        target_host = h.meta.get("target_host")
        if target_host:
            target_user = h.meta.get("target_user")
            if target_user:
                target_host = f"{target_user}@{target_host}"
            cmd.extend(["--target-host", target_host])
        env = {}
        ssh_port = h.meta.get("ssh_port")
        if ssh_port:
            env["NIX_SSHOPTS"] = f"-p {ssh_port}"

        ret = h.run(cmd, check=False, extra_env=env)
        # re-retry switch if the first time fails
        if ret.returncode != 0:
            ret = h.run(cmd, extra_env=env)

    g.run_function(deploy)


@task
def build_local(c: Any, hosts: str = "") -> None:
    """
    Build nixos configurations locally. Use `inv build-local --hosts ryan` to build a single server
    """
    g = DeployGroup(get_hosts(hosts))

    def build_local(h: DeployHost) -> None:
        h.run_local(
            [
                "nixos-rebuild",
                "build",
                "--option",
                "accept-flake-config",
                "true",
                "--option",
                "keep-going",
                "true",
                "--flake",
                f".#{h.host}",
            ]
        )

    g.run_function(build_local)


@task
def flake_check(c: Any) -> None:
    """
    Run nix checks on this repo (may need a aarch64 remote builder configured)
    """
    cmd = "nix --extra-experimental-features 'nix-command flakes' flake check --option allow-import-from-derivation true"
    print(f"$ {cmd}")
    os.system(cmd)


def document_cards(hosts: DeployGroup) -> str:
    """
    Documents PCI expansion cards and returns a markdown string.
    """

    def get_slots(h: DeployHost) -> List[str]:
        ret = []

        # get pci ids in the same order as inxi
        dmi_slots = h.run(
            "nix-shell -p 'dmidecode' --run \"sudo dmidecode -t slot\"",
            stdout=subprocess.PIPE,
            check=False,
        )
        # fails on our m1 aarch64 linux machine
        if dmi_slots.returncode != 0:
            return []
        for slot in dmi_slots.stdout.split("System Slot Information")[1:]:
            description = ""
            for line in slot.splitlines():
                if "Bus Address" in line:
                    pciid = line.split(": ")[1].strip()
                    # get slot descriptions
                    description = h.run(
                        f"nix-shell -p 'pciutils' --run \"lspci -m -s {pciid}\"",
                        stdout=subprocess.PIPE,
                    )
                    description = description.stdout.strip()
                    description = description.replace(' "', ", ")
                    description = description.replace('"', "")
            if len(description) == 0:
                ret += ["No device/PCI ID."]
            else:
                ret += [description]
        return ret

    def doc_cards(h: DeployHost) -> str:
        result = ""
        descriptions = get_slots(h)
        descriptions.reverse()  # reverse so pop gives the first
        inxi_slots = h.run(
            "nix-shell -p 'inxi.override { withRecommends = true; }' --run \"sudo inxi --slots -xxx -c0 --wrap-max 200\"",
            stdout=subprocess.PIPE,
        )
        for line in inxi_slots.stdout.splitlines():
            is_device_line = False
            # print slot description or "PCI Slots:"
            if "status: available" in line.lower():
                line = f"- ✅{line}"
                is_device_line = True
            if "status: in use" in line.lower():
                line = f"- ❌{line}"
                is_device_line = True
            result += f"{line}   \n"
            # print expansion card description
            if is_device_line:
                if len(descriptions) == 0:
                    result += "Error\n"
                else:
                    result += f"{descriptions.pop()}  \n"
        return f"### {h.host} \n\n{result} \n\n"

    def doc_cards_safe(h: DeployHost) -> str:
        try:
            return doc_cards(h)
        except Exception as e:
            print(f"Error: {e}")
            return f"### {h.host} \n\nError: in fetching expansion card data (host offline?) \n\n"

    results = hosts.run_function(doc_cards_safe)
    results2 = list(
        map(
            lambda result: result.result,
            list(sorted(results, key=lambda i: i.host.host)),
        )
    )
    return "".join(results2)


def document_nixos(_hosts: List[str]) -> None:
    """
    Generate documentation, expects "hostname.r"
    """
    hosts = DeployGroup([DeployHost(h, user="root") for h in _hosts])

    # generate per-host docs
    def doc_host(h: DeployHost) -> None:
        h.run_local(f"cd ./docs/hosts && ../generate-host-info.sh {h.host}")

    hosts.run_function(doc_host)
    # generate expansion cards docs
    cards = document_cards(hosts)
    content = f"""# List of slots

Note that ubuntu workstations and servers don't appear in this list.

{cards}
"""
    (ROOT / "docs" / "expansion_cards_autogen.md").write_text(content)


def get_lldp_neighbors(hosts: List[str]) -> None:
    """
    Get LLDP-discovered neighbors, expects "hostname.r"
    """
    tum = DeployGroup([DeployHost(h, user="root") for h in HOSTS])

    def doc_tum(h: DeployHost) -> None:
        h.run_local(f"../../get-lldp-neighbors.sh {h.host}")

    pwd = os.getcwd()
    os.chdir("docs/hosts")
    if not os.path.exists("lldp"):
        os.mkdir("lldp")
    os.chdir("lldp")
    tum.run_function(doc_tum)
    os.system("../../generate-lldp-graph.sh")
    os.chdir("..")
    shutil.rmtree("lldp", ignore_errors=True)
    os.chdir(pwd)


HOSTS = [
    "astrid.dos.cit.tum.de",
    "dan.dos.cit.tum.de",
    "mickey.dos.cit.tum.de",
    "yasmin.dos.cit.tum.de",
    "graham.dos.cit.tum.de",
    "ryan.dos.cit.tum.de",
    "christina.dos.cit.tum.de",
    "jackson.dos.cit.tum.de",
    "adelaide.dos.cit.tum.de",
    "wilfred.dos.cit.tum.de",
    "river.dos.cit.tum.de",
    "jack.dos.cit.tum.de",
    "clara.dos.cit.tum.de",
    "clockwork.dos.cit.tum.de",
    "amy.dos.cit.tum.de",
    "rose.dos.cit.tum.de",
    "vislor.dos.cit.tum.de",
    "irene.dos.cit.tum.de",
    "xavier.dos.cit.tum.de",
    "ian.dos.cit.tum.de",
    "ace.dos.cit.tum.de",
    "jamie.dos.cit.tum.de",
    "martha.dos.cit.tum.de",
    "eliza.dos.cit.tum.de",
    "steve.dos.cit.tum.de",
    "polly.dos.cit.tum.de",
]

# used for different IPMI power readings
MANUFACTURERS = dict(
    {
        "dell": [
            "ryan.dos.cit.tum.de",
            "graham.dos.cit.tum.de",
            "astrid.dos.cit.tum.de",
            "dan.dos.cit.tum.de",
            "mickey.dos.cit.tum.de",
            "vislor.dos.cit.tum.de",
            "xavier.dos.cit.tum.de",
            "jamie.dos.cit.tum.de",
            "martha.dos.cit.tum.de",
        ],
        "supermicro": [
            "jackson.dos.cit.tum.de",
            "christina.dos.cit.tum.de",
            "adelaide.dos.cit.tum.de",
            "wilfred.dos.cit.tum.de",
            "river.dos.cit.tum.de",
            "jack.dos.cit.tum.de",
            "clara.dos.cit.tum.de",
            "amy.dos.cit.tum.de",
            "rose.dos.cit.tum.de",
            "eliza.dos.cit.tum.de",
            "steve.dos.cit.tum.de",
        ],
        "gigabyte": [
            "polly.dos.cit.tum.de"
        ]
    }
)


HAS_TTY = sys.stderr.isatty()


def color_text(code: int, file: IO[Any] = sys.stdout) -> Callable[[str], None]:
    def wrapper(text: str) -> None:
        if HAS_TTY:
            print(f"\x1b[{code}m{text}\x1b[0m", file=file)
        else:
            print(text, file=file)

    return wrapper


warn = color_text(31, file=sys.stderr)
info = color_text(32)


@task
def deploy(c: Any) -> None:
    """
    Deploy to servers
    """
    deploy_nixos([DeployHost(h, user="root") for h in HOSTS])


@task
def generate_facter_json(c: Any, hosts: str = "") -> None:
    """
    Deploy to servers
    """

    def deploy(h: DeployHost) -> None:
        ret = h.run(
            ["nix", "run", "--refresh", "github:numtide/nixos-facter"],
            stdout=subprocess.PIPE,
        )
        name = h.host.split(".")[0]
        path = ROOT / "hosts" / f"{name}-facter.json"
        path.write_text(ret.stdout)

    if hosts != "":
        host_list = hosts.split(",")
    else:
        host_list = HOSTS
    g = DeployGroup([DeployHost(h, user="root") for h in host_list])
    g.run_function(deploy)


@task
def deploy_joy(c: Any) -> None:
    """
    Deploy to Nvidia jetson
    """
    host = DeployHost(
        "yasmin.dos.cit.tum.de",
        user="root",
        forward_agent=True,
        command_prefix="joy",
        meta=dict(
            flake_attr="joy",
            target_user="root",
            flake_path="/var/lib/nixos-config",
        ),
    )
    deploy_nixos([host])


@task
def deploy_ruby(c: Any) -> None:
    """
    Deploy to riscv server
    """
    host = DeployHost(
        "graham.dos.cit.tum.de",
        user="root",
        forward_agent=True,
        command_prefix="ruby",
        meta=dict(
            target_user="root",
            target_host="ruby.r",
            flake_attr="ruby",
            flake_path="/var/lib/nixos-config",
        ),
    )
    deploy_nixos([host])


@task
def deploy_tegan(c: Any) -> None:
    """
    Deploy to riscv server
    """
    host = DeployHost(
        "graham.dos.cit.tum.de",
        user="root",
        forward_agent=True,
        command_prefix="tegan",
        meta=dict(
            target_user="root",
            target_host="tegan.dos.cit.tum.de",
            flake_attr="tegan",
            flake_path="/var/lib/nixos-config",
        ),
    )
    deploy_nixos([host])


@task
def deploy_ace(c: Any) -> None:
    """
    Deploy to morello server
    """
    host = DeployHost(
        "eliza.dos.cit.tum.de",
        user="root",
        forward_agent=True,
        command_prefix="ace",
        meta=dict(
            target_user="root",
            target_host="ace.dos.cit.tum.de",
            flake_attr="ace",
            flake_path="/var/lib/nixos-config",
        ),
    )
    deploy_nixos([host])


def nspawn_container_host(name: str, target_host: str | None = None) -> DeployHost:
    """
    NixOS nspawn container inside an RBG Ubuntu VM (modules/nspawn-container.nix).
    :22 is the Ubuntu host, the container's sshd listens on :2222.
    """
    return DeployHost(
        "graham.dos.cit.tum.de",
        user="root",
        forward_agent=True,
        command_prefix=name,
        meta=dict(
            target_user="root",
            target_host=target_host or f"{name}.r",
            ssh_port=2222,
            flake_attr=name,
            flake_path="/var/lib/nixos-config",
        ),
    )


@task
def deploy_doctor(c: Any) -> None:
    """
    Deploy to doctor (monitoring + borg repos, container on dosvm5)
    """
    deploy_nixos([nspawn_container_host("doctor")])


@task
def deploy_nixcache(c: Any) -> None:
    """
    Deploy to nixcache (cache.dos.cit.tum.de/niks3, container on dosvm4)
    """
    deploy_nixos([nspawn_container_host("nixcache")])


@task
def deploy_login(c: Any) -> None:
    """
    Deploy to login (ssh jumphost, container on dosvm3)
    """
    # not part of the tinc network
    deploy_nixos([nspawn_container_host("login", "login.dos.cit.tum.de")])


@task
def deploy_host(c: Any, host: str) -> None:
    """
    Deploy to a single host, i.e. inv deploy-host --host 192.168.1.2
    """
    deploy_nixos([DeployHost(host, user="root")])


@task
def deploy_local(c: Any, kexec: bool = False) -> None:
    """
    Deploy NixOS configuration on the same machine. The NixOS configuration is
    selected based on the hostname. Pass --kexec to reboot via kexec after deployment.
    """
    c.run("""sudo nixos-rebuild switch --flake .#""")
    if kexec:
        c.run("sudo systemctl disable --now --runtime auto-upgrade.timer")
        result = c.run("loginctl list-sessions -j", hide=True)
        sessions = json.loads(result.stdout)
        current_user = os.environ.get("USER", "")
        other_sessions = [
            s for s in sessions
            if s.get("class") == "user" and s.get("user") != current_user
        ]
        if other_sessions:
            print("Other users are currently logged in:")
            for s in other_sessions:
                print(f"  {s.get('user')} (session {s.get('session')}, tty {s.get('tty')})")
            answer = input("Proceed with kexec anyway? [y/N] ").strip().lower()
            if answer != "y":
                print("Skipping kexec.")
                return
        c.run("sudo systemctl kexec")


@task
def update_docs(c: Any, hosts: str = "") -> None:
    """
    Regenerate docs for all servers
    """
    if hosts != "":
        host_list = hosts.split(",")
    else:
        host_list = HOSTS
    document_nixos(host_list)


@task
def document_craig(c: Any) -> None:
    """
    Dump craigs (switch) config to encrypted docs/hosts/craig.sops
    """
    # needs encryption because i dont trust the "encryption" used by the admin password found in that file
    craig_sops = f"{ROOT}/docs/hosts/craig.sops"
    with tempfile.TemporaryDirectory() as tmpdir:
        c.run(
            f"ssh ADMIN@craig-mgmt.dos.cit.tum.de 'no cli pagination; show startup-config; exit' > {tmpdir}/craig.txt || true"
        )  # ssh always terminates with 255
        print("Diff old <> new config:")
        c.run(f"diff <(sops -d {craig_sops}) {tmpdir}/craig.txt || true")
        print("Diff end.")
        c.run(f"mv {tmpdir}/craig.txt {craig_sops}")
        c.run(f"sops -e {craig_sops} > {tmpdir}/craig.sops")
        c.run(f"mv {tmpdir}/craig.sops {craig_sops}")
        print(f"Wrote and encrypted {craig_sops}")


@task
def update_lldp_info(c: Any, hosts: str = "") -> None:
    """
    Regenerate lldp info for all servers
    """
    if hosts != "":
        host_list = hosts.split(",")
    else:
        host_list = HOSTS
    get_lldp_neighbors(host_list)


def decrypt_host_keys(c: Any, host: str, tmpdir: str) -> None:
    os.mkdir(f"{tmpdir}/etc")
    os.mkdir(f"{tmpdir}/etc/ssh")
    for keyname in [
        "ssh_host_rsa_key",
        "ssh_host_rsa_key.pub",
        "ssh_host_ed25519_key",
        "ssh_host_ed25519_key.pub",
    ]:
        if keyname.endswith(".pub"):
            os.umask(0o133)
        else:
            os.umask(0o177)
        c.run(
            f"sops --extract '[\"{keyname}\"]' -d {ROOT}/hosts/{host}.yml > {tmpdir}/etc/ssh/{keyname}"
        )


@task
def ssh_install_nixos(c: Any, machine: str, hostname: str) -> None:
    """
    format disks and install nixos, i.e.: inv ssh-install-nixos --machine adelaide --hostname root@adelaide.dse.in.tum.de
    """
    ask = input(f"Are you sure you want to install .#{machine} on {hostname}? [y/N] ")
    if ask != "y":
        return

    with tempfile.TemporaryDirectory() as tmpdir:
        decrypt_host_keys(c, machine, tmpdir)
        c.run(
            f"nix run github:nix-community/nixos-anywhere#nixos-anywhere -- --flake .#{machine} --extra-files {tmpdir} {hostname}",
            echo=True,
        )


@task
def install_ssh_hostkeys(c: Any, machine: str, hostname: str) -> None:
    """
    Install ssh host keys stored in sops files on a remote host, i.e. inv install-ssh-hostkeys --machine mickey --hostname mickey.dos.cit.tum.de
    """
    with tempfile.TemporaryDirectory() as tmpdir:
        decrypt_host_keys(c, machine, tmpdir)
        c.run("mkdir -p /etc/ssh", pty=True)
        host = DeployHost(hostname, user="root")
        cmds = []
        for keyname in Path(f"{tmpdir}/etc/ssh").iterdir():
            cmds.append(f"echo '{keyname.read_text()}' > /etc/ssh/{keyname.name}")
        host.run(";".join(cmds))


@task
def print_tinc_key(c: Any, hosts: str) -> None:
    for h in get_hosts(hosts):
        h.run("tinc.retiolum export")


@task
def print_age_key(c: Any, host: str) -> None:
    """
    Scans for the host key via ssh an converts it to age, i.e. inv scan-age-keys --host <hostname>
    """
    import subprocess

    proc = subprocess.run(
        [
            "sops",
            "--extract",
            '["ssh_host_ed25519_key.pub"]',
            "-d",
            f"{ROOT}/hosts/{host}.yml",
        ],
        text=True,
        stdout=subprocess.PIPE,
        check=True,
    )
    print("###### Age key ######")
    subprocess.run(
        ["nix", "run", "--inputs-from", ".#", "nixpkgs#ssh-to-age"],
        input=proc.stdout,
        check=True,
        text=True,
    )


@task
def generate_ssh_cert(c: Any, host: str) -> None:
    """
    Generate ssh cert for host, i.e. inv generate-ssh-cert bill
    """
    h = host
    sops_file = f"{ROOT}/hosts/{host}.yml"
    with tempfile.TemporaryDirectory() as tmpdir:
        # should we use ssh-keygen -A (Generate host keys of all default key tpyes) here?
        c.run(f"mkdir -p {tmpdir}/etc/ssh")
        for keytype in ["rsa", "ed25519"]:
            res = c.run(
                f"sops --extract '[\"ssh_host_{keytype}_key.pub\"]' -d {sops_file}",
                warn=True,
            )
            privkey = Path(f"{tmpdir}/etc/ssh/ssh_host_{keytype}_key")
            pubkey = Path(f"{tmpdir}/etc/ssh/ssh_host_{keytype}_key.pub")
            if len(res.stdout) == 0:
                # create host key with comment -c and empty passphrase -N ''
                c.run(
                    f"ssh-keygen -f {privkey} -t {keytype} -C 'host key for host {host}' -N ''"
                )
                c.run(
                    f"sops --set '[\"ssh_host_{keytype}_key\"] {json.dumps(privkey.read_text())}' {sops_file}"
                )
                c.run(
                    f"sops --set '[\"ssh_host_{keytype}_key.pub\"] {json.dumps(pubkey.read_text())}' {sops_file}"
                )
            else:
                # save existing cert so we can generate an ssh certificate
                pubkey.write_text(res.stdout)

        os.umask(0o077)
        c.run(
            f"sops --extract '[\"ssh-ca\"]' -d {ROOT}/modules/sshd/ca-keys.yml > {tmpdir}/ssh-ca"
        )
        # .dse.in.tum.de is legacy, remove soon
        valid_hostnames = f"{h}.r,{h}.dse.in.tum.de,{h}.dos.cit.tum.de,{h}.thalheim.io"
        pubkey_path = f"{tmpdir}/etc/ssh/ssh_host_ed25519_key.pub"
        c.run(
            f"ssh-keygen -h -s {tmpdir}/ssh-ca -n {valid_hostnames} -I {h} {pubkey_path}"
        )
        signed_key_src = f"{tmpdir}/etc/ssh/ssh_host_ed25519_key-cert.pub"
        signed_key_dst = f"{ROOT}/modules/sshd/certs/{host}-cert.pub"
        c.run(f"mv {signed_key_src} {signed_key_dst}")


@task
def update_sops_files(c: Any) -> None:
    """
    Update all sops yaml and json files according to .sops.yaml rules
    """

    with open(f"{ROOT}/.sops.yaml", "w") as f:
        print("# AUTOMATICALLY GENERATED WITH:", file=f)
        print("# $ inv update-sops-files", file=f)

    c.run(f"nix --extra-experimental-features 'nix-command flakes' eval --json -f {ROOT}/sops.yaml.nix | yq e -P - >> {ROOT}/.sops.yaml")
    c.run(
        f"""
find {ROOT} \
        -not -path "{ROOT}/.github/*" \
        -not -path "{ROOT}/modules/jumphost/*.yml" \
        -not -path "{ROOT}/modules/monitoring/*.yml" \
        -not -path "{ROOT}/.mergify.yml" \
        -type f \
        \\( -iname '*.enc.json' -o -iname '*.yml' \\) \
        -print0 | \
        xargs -0 -n1 sops updatekeys --yes
"""
    )


def wait_for_host(host: str, shutdown: bool = False) -> None:
    import time

    while True:
        res = subprocess.run(
            ["ping", "-q", "-c", "1", "-w", "2", host], stdout=subprocess.DEVNULL
        )
        if shutdown:
            if res.returncode == 1:
                break
        else:
            if res.returncode == 0:
                break
        time.sleep(1)
        sys.stdout.write(".")
        sys.stdout.flush()


def ipmi_password(c: Any) -> str:
    return c.run(
        """sops -d --extract '["ipmi-passwords"]' secrets.yml""", hide=True
    ).stdout


@task
def generate_password(c: Any, user: str = "root") -> None:
    """
    Generate password hashes for users i.e. for root in ./hosts/$HOSTNAME.yml
    """
    passw = c.run(
        "nix shell --inputs-from . nixpkgs#xkcdpass -c xkcdpass --numwords 3 --delimiter - --count 1",
        echo=True,
    ).stdout
    out = c.run(f"echo '{passw}' | mkpasswd -m sha-512 -s", echo=True)
    print("# Add the following secrets")
    print(f"{user}-password: {passw}")
    print(f"{user}-password-hash: {out.stdout}")


def check_expired_accounts():
    """
    Check for expired student accounts and return the data
    """
    import re

    students_file = ROOT / "modules" / "users" / "students.nix"

    # Parse the students.nix file for expires lines
    with open(students_file, "r") as f:
        content = f.read()

    # Find all user blocks with expires field
    # Pattern to match user = { ... expires = "YYYY-MM-DD"; ... }
    user_pattern = r'(\w+)\s*=\s*\{[^}]*expires\s*=\s*"(\d{4}-\d{2}-\d{2})"[^}]*\}'

    expired = []
    expiring = []
    today = datetime.now().date()

    # Find all matches
    for match in re.finditer(user_pattern, content, re.DOTALL):
        username = match.group(1)
        expires_str = match.group(2)
        try:
            expires_date = datetime.strptime(expires_str, "%Y-%m-%d").date()
        except ValueError as e:
            msg = f"Invalid expires date {expires_str!r} for user {username!r} in {students_file}: {e}"
            raise ValueError(msg) from e

        # Skip if this is inside a comment
        # Check if the line with expires is commented
        expires_line_start = match.start(2)
        line_start = content.rfind("\n", 0, expires_line_start) + 1
        line = content[line_start:expires_line_start]
        if "#" in line:
            continue

        days_until_expiry = (expires_date - today).days

        if days_until_expiry < 0:
            expired.append((username, expires_str, -days_until_expiry))
        elif days_until_expiry <= 30:
            expiring.append((username, expires_str, days_until_expiry))

    # Sort by expiration date
    expired.sort(key=lambda x: x[1])
    expiring.sort(key=lambda x: x[2])

    return {"expired": expired, "expiring": expiring, "today": today.isoformat()}


@task
def expired_accounts(c: Any) -> None:
    """
    Check for expired student accounts (human-readable output)
    """
    data = check_expired_accounts()
    expired = data["expired"]
    expiring = data["expiring"]
    today = data["today"]

    if expired:
        print(f"\n❌ Expired student accounts (as of {today}):")
        print("-" * 60)
        for username, expires, days_ago in expired:
            print(f"  {username:<20} Expired: {expires} ({days_ago} days ago)")
        print(f"\nTotal expired accounts: {len(expired)}")
        print(
            "\nAction required: Move these users to deletedUsers in modules/users/default.nix"
        )
    else:
        print("\n✅ No expired student accounts found.")

    if expiring:
        print("\n⚠️  Student accounts expiring within 30 days:")
        print("-" * 60)
        for username, expires, days_left in expiring:
            print(f"  {username:<20} Expires: {expires} ({days_left} days)")

    # Summary
    print("\n📊 Summary:")
    print(f"  Expired: {len(expired)}")
    print(f"  Expiring soon: {len(expiring)}")
    print(f"  Total accounts checked: {len(expired) + len(expiring)}")


@task
def expired_accounts_json(c: Any) -> None:
    """
    Check for expired student accounts (JSON output for automation)
    """
    data = check_expired_accounts()

    # Convert to JSON-friendly format - only include what GitHub action needs
    result = {
        "expired": [
            {"username": username, "expiration_date": expires}
            for username, expires, days_ago in data["expired"]
        ],
        "expired_count": len(data["expired"]),
    }

    print(json.dumps(result, indent=2))


@task
def expired_accounts_create_issues(c: Any) -> None:
    """
    Create GitHub issues for expired student accounts
    """
    data = check_expired_accounts()
    expired = data["expired"]

    if not expired:
        print("No expired accounts found.")
        return

    print(f"Found {len(expired)} expired accounts")

    for username, expires, days_ago in expired:
        print(f"\nProcessing expired account: {username}")

        # Check if an issue already exists
        result = c.run(
            f'gh issue list --search "Expired student account: {username}" --state all --json number --jq ".[0].number"',
            hide=True,
            warn=True,
        )

        if result.ok and result.stdout.strip():
            issue_number = result.stdout.strip()
            print(f"  Issue already exists: #{issue_number}")
            continue

        print(f"  Creating issue for {username}")

        # Create the issue body
        issue_body = f"""## Expired Student Account

**Username:** {username}
**Expiration Date:** {expires}
**Days Expired:** {days_ago}

This student account has expired and should be reviewed for removal.

### Action Items
- [ ] Verify the student has completed their work
- [ ] Back up any important data if needed
- [ ] Move the user to `deletedUsers` in `modules/users/default.nix`
- [ ] Remove SSH keys and any special access permissions
- [ ] Deploy changes to affected systems

### How to remove the user
1. Edit `modules/users/students.nix`
2. Remove the user definition
3. Add the username to `users.deletedUsers` in `modules/users/default.nix`
4. Commit and create a PR

cc @TUM-DSE/chair-members"""

        # Create the issue
        c.run(
            f"gh issue create "
            f'--title "Expired student account: {username}" '
            f"--body {shlex.quote(issue_body)} ",
            echo=True,
        )


@task
def generate_tinc_key(c: Any, hostname: str) -> None:
    """
    Generate tinc private key for a given hostname
    """
    with tempfile.TemporaryDirectory() as tmp:
        c.run(
            f"nix shell --inputs-from . nixpkgs#tinc_pre -c tinc --batch --config {tmp} generate-ed25519-keys",
            echo=True,
        )
        ed25519_key = (Path(tmp) / "ed25519_key.priv").read_text()
        ed25519_pubkey = (Path(tmp) / "ed25519_key.pub").read_text()
        keys = {
            "tinc-key": ed25519_key,
            "tinc-pubkey": ed25519_pubkey,
        }
        for key, value in keys.items():
            c.run(
                f"sops --set '[\"{key}\"] {json.dumps(value)}' {ROOT}/hosts/{hostname}.yml"
            )


@task
def add_server(c: Any, hostname: str) -> None:
    """
    Generate new server keys and configurations for a given hostname and hardware config
    """

    import subprocess

    print(f"Adding {hostname}")

    keys = None
    with open(f"{ROOT}/pubkeys.json", "r") as f:
        keys = f.read()
    keys = json.loads(keys)
    if keys["machines"].get(hostname, None):
        print("Configuration already exists")
        exit(-1)
    keys["machines"][hostname] = ""
    with open(f"{ROOT}/pubkeys.json", "w") as f:
        json.dump(keys, f, indent=2)

    update_sops_files(c)

    sops_file = f"{ROOT}/hosts/{hostname}.yml"

    print("Generating Password")
    size = 12
    chars = string.ascii_letters + string.digits
    passwd = "".join(random.choice(chars) for x in range(size))
    passwd_hash = subprocess.check_output(
        ["mkpasswd", "-m", "sha-512", "-s"], input=passwd, text=True
    )
    with open(sops_file, "w") as hosts:
        hosts.write(f"root-password: {passwd}\n")
        hosts.write(f"root-password-hash: {passwd_hash}")
    enc_out = subprocess.check_output(["sops", "-e", f"{sops_file}"], text=True)
    with open(sops_file, "w") as hosts:
        hosts.write(enc_out)

    print("Generating SSH certificate")
    generate_ssh_cert(c, hostname)

    print("Generating Tinc key")
    generate_tinc_key(c, hostname)

    print("Generating age key")
    key_ed = subprocess.Popen(
        ["sops", "--extract", '["ssh_host_ed25519_key.pub"]', "-d", sops_file],
        stdout=subprocess.PIPE,
    )

    age = subprocess.check_output(
        ["nix", "run", "--inputs-from", ".#", "nixpkgs#ssh-to-age"],
        text=True,
        stdin=key_ed.stdout,
    )
    age = age.rstrip()

    print("Updating pubkeys.json")
    keys = None
    with open(f"{ROOT}/pubkeys.json", "r") as f:
        keys = json.load(f)
    keys["machines"][hostname] = age
    with open(f"{ROOT}/pubkeys.json", "w") as f:
        json.dump(keys, f, indent=2)

    print("Updating sops files")
    update_sops_files(c)

    example_host_config = f"""{{
  pkgs,
  lib,
  ...
}}: {{
  imports = [
    ../modules/hardware/placeholder.nix
    # ../modules/nfs/client.nix
  ];

  disko.rootDisk = "/dev/disk/by-id/nvme-<MANUFACTURER>_<MODEL>_<SERIAL>";

  networking.hostName = "{hostname}";

  system.stateVersion = "25.11";
}}"""
    print(f"Writing example hosts/{hostname}.nix")
    with open(f"{ROOT}/hosts/{hostname}.nix", "w") as f:
        f.write(example_host_config)

    c.run(
        "git add "
        + f"{ROOT}/hosts/{hostname}.nix "
        + f"{ROOT}/hosts/{hostname}.yml "
        + f"{ROOT}/pubkeys.json "
        + f"{ROOT}/.sops.yaml "
        + f"{ROOT}/modules/secrets.yml "
        + f"{ROOT}/modules/sshd/certs/{hostname}-cert.pub"
    )


def mgmt_hostname(hostname: str) -> str:
    splits = hostname.split(".")
    splits[0] = f"{splits[0]}-mgmt"
    return ".".join(splits)


def ipmitool(c: Any, host: str, cmd: str) -> subprocess.CompletedProcess:
    print(f"""ipmitool -I lanplus -H {host} -U ADMIN -P '{ipmi_password(c)}' {cmd}""")
    return c.run(
        f"""ipmitool -I lanplus -H {host} -U ADMIN -P '{ipmi_password(c)}' {cmd}""",
        pty=True,
    )


@task
def ipmi_serial(c: Any, host: str = "") -> None:
    """
    Connect to the serial console of a server via IPMI
    """
    ipmitool(c, host, "sol info")
    try:
        ipmitool(c, host, "sol deactivate")
    except Exception:
        pass
    ipmitool(c, host, "sol activate")


@task
def ipmi_powerconsumption(c: Any) -> None:
    """
    Measure the power consumption of our servers via IPMI. Note that this does not include all servers.
    """

    total = 0
    hosts = []

    # dell:
    # ipmitool -I lanplus -H 172.24.90.7 -U ADMIN -a sensor get Pwr\ Consumption
    for hostname in MANUFACTURERS["dell"]:
        hosts += [hostname.split(".")[0]]
        hostname = mgmt_hostname(hostname)
        print(hostname)
        res = ipmitool(c, hostname, "sensor get Pwr\\ Consumption")
        reading = [
            line for line in res.stdout.splitlines() if "Sensor Reading" in line
        ][0]
        reading = reading.strip().split(":")[1].strip().split(" ")[0]
        total += int(reading)
        print(f"  {reading} Watts")
        print("")

    # supermicro:
    # ipmitool -I lanplus -H 172.24.90.7 -U ADMIN -a dcmi power reading
    for hostname in MANUFACTURERS["supermicro"]:
        hosts += [hostname.split(".")[0]]
        hostname = mgmt_hostname(hostname)
        print(hostname)
        res = ipmitool(c, hostname, "dcmi power reading")
        reading = [
            line
            for line in res.stdout.splitlines()
            if "Instantaneous power reading:" in line
        ][0]
        reading = reading.strip().split(":")[1].strip().split(" ")[0]
        total += int(reading)
        print(f"  {reading} Watts")
        print("")

    print("")
    print(f"  Measured hosts: {hosts}")
    print(f"  Total Consumption: {total} Watts")
    print("")


@task
def ipmi_powercycle(c: Any, host: str = "") -> None:
    """
    Power cycle a host via IPMI
    """
    ipmitool(c, host, "power cycle")


@task
def ipmi_reboot_bmc(c: Any, host: str = "") -> None:
    """
    Reboot the BMC (IPMI firmware)
    """
    ipmitool(c, host, "bmc reset cold")


def ipmi_boot(c: Any, host: str, bootdev: str) -> None:
    ipmitool(c, host, f"chassis bootdev {bootdev}")
    ipmitool(c, host, "power cycle")


@task
def ipmi_boot_bios(c: Any, host: str = "") -> None:
    """
    Set the next boot to bios and reboot
    """
    ipmi_boot(c, host, "bios")


@task
def ipmi_boot_pxe(c: Any, host: str = "") -> None:
    """
    Set the next boot to pxe and reboot
    """
    ipmi_boot(c, host, "pxe")


def ipxe_mac(mac: str) -> str:
    """
    Format a MAC address like iPXE's ${mac:hexhyp}, which is what
    modules/netboot looks up.
    """
    digits = re.sub(r"[:.-]", "", mac).lower()
    if not re.fullmatch(r"[0-9a-f]{12}", digits):
        raise ValueError(f"not a MAC address: {mac!r}")
    return "-".join(digits[i : i + 2] for i in range(0, 12, 2))


def configured_mac(name: str) -> str:
    res = subprocess.run(
        [
            "nix",
            "eval",
            "--json",
            f"{ROOT}#nixosConfigurations.doctor.config.networking.doctorwho.hosts",
            "--apply",
            f'hosts: hosts."{name}".mac or null',
        ],
        check=True,
        text=True,
        stdout=subprocess.PIPE,
    )
    mac = json.loads(res.stdout)
    if mac is None:
        raise SystemExit(f"no mac for {name} in modules/hosts.nix, pass --mac")
    return mac


NETBOOT_ARMED = "/var/lib/netboot/armed"


def netboot_server() -> DeployHost:
    return DeployHost("doctor.r", user="root", port=2222)


@task
def netboot(c: Any, host: str, mac: str = "", ipmi: bool = True) -> None:
    """
    Boot a server into the NixOS installer: inv netboot --host amy.dos.cit.tum.de

    The MAC of the booting NIC is taken from modules/hosts.nix unless --mac is
    given. Use --no-ipmi to power cycle the machine yourself.
    """
    mac = ipxe_mac(mac or configured_mac(host.split(".")[0]))
    marker = f"{NETBOOT_ARMED}/{mac}"
    log = "/var/log/nginx/netboot.log"
    server = netboot_server()

    # Only requests logged after this point belong to this boot.
    seen = int(
        server.run(
            f"touch {marker}; if [ -e {log} ]; then wc -l < {log}; else echo 0; fi",
            stdout=subprocess.PIPE,
        ).stdout
    )
    try:
        if ipmi:
            bmc = mgmt_hostname(host)
            # without efiboot some BMCs switch the next boot to legacy BIOS
            ipmitool(c, bmc, "chassis bootdev pxe options=efiboot")
            ipmitool(c, bmc, "power cycle")
        print(f"Waiting for {host} ({mac}) to fetch the installer, Ctrl-C to abort")
        request = server.run(
            f"while ! tail -n +{seen + 1} {log} 2>/dev/null"
            f" | grep -m1 -F 'boot.ipxe?mac={mac} HTTP'; do sleep 2; done",
            stdout=subprocess.PIPE,
        ).stdout
        print(f"{host} is booting the installer, once it is up: ssh root@{request.split()[0]}")
    finally:
        server.run(f"rm -f {marker}")


@task
def netboot_status(c: Any) -> None:
    """
    List the MAC addresses that get the installer on their next network boot
    """
    netboot_server().run(
        f"find {NETBOOT_ARMED} -type f -printf '%f armed since %TF %TR\\n'"
    )


@task
def netboot_disarm(c: Any, host: str = "", mac: str = "") -> None:
    """
    Stop offering the installer to a server, i.e. after an interrupted inv netboot
    """
    if not host and not mac:
        raise SystemExit("pass --host or --mac")
    mac = ipxe_mac(mac or configured_mac(host.split(".")[0]))
    netboot_server().run(f"rm -fv {NETBOOT_ARMED}/{mac}")


@task
def run(c: Any, command: str, hosts: str = "") -> None:
    """
    Run provided command on the given hosts, if no host list is provided, than the command is run on all hosts.
    """
    if hosts == "":
        g = DeployGroup([DeployHost(h, user="root") for h in HOSTS])
    else:
        g = DeployGroup(get_hosts(hosts))
    g.run(command)


@task
def reboot(c: Any, hosts: str = "") -> None:
    """
    Reboot hosts. example usage: fab --hosts clara.r,donna.r reboot
    """
    deploy_hosts = [DeployHost(h, user="root") for h in hosts.split(",")]
    for h in deploy_hosts:
        g = DeployGroup([h])
        g.run("reboot &")

        print(f"Wait for {h.host} to shutdown", end="")
        sys.stdout.flush()
        wait_for_host(h.host, shutdown=True)
        print("")

        print(f"Wait for {h.host} to start", end="")
        sys.stdout.flush()
        wait_for_host(h.host)
        print("")


@task
def cleanup_gcroots(c: Any, hosts: str = "") -> None:
    deploy_hosts = [DeployHost(h, user="root") for h in hosts.split(",")]
    for h in deploy_hosts:
        g = DeployGroup([h])
        g.run("find /nix/var/nix/gcroots/auto -type s -delete")
        g.run("systemctl restart nix-gc")


@task
def restore_host_keys(c: Any, host: str = "") -> None:
    """
    Restore host ssh keys based on sops files
    """
    key_files = [
        "ssh_host_ed25519_key",
        "ssh_host_ed25519_key.pub",
        "ssh_host_rsa_key",
        "ssh_host_rsa_key.pub",
    ]
    h = DeployHost(host, user="root", host_key_check=HostKeyCheck.NONE)
    for key in key_files:
        hostname = host.split(".")[0]
        result = h.run_local(
            f"sops --extract '[\"{key}\"]' -d {ROOT}/hosts/{hostname}.yml",
            stdout=subprocess.PIPE,
        )
        h.run(f"echo '{result.stdout}' > /etc/ssh/{key}")


@task
def update_host_keys(c: Any, hosts: str = "") -> None:
    """
    Update host ssh keys in corresponding host.yml
    """
    key_files = [
        "ssh_host_ed25519_key",
        "ssh_host_ed25519_key.pub",
        "ssh_host_rsa_key",
        "ssh_host_rsa_key.pub",
    ]
    if hosts == "":
        g = DeployGroup([DeployHost(h, user="root") for h in HOSTS])
    else:
        g = DeployGroup(get_hosts(hosts))
    for key in key_files:
        results = g.run(f"cat /etc/ssh/{key}", stdout=subprocess.PIPE)
        for result in results:
            hostname = result.host.host.split(".")[0]
            sops_file = f"{ROOT}/hosts/{hostname}.yml"
            c.run(
                f"sops --set '[\"{key}\"] {json.dumps(result.result.stdout)}' {sops_file}"
            )


def get_k3s_kubeconfig(c: Any) -> None:
    master = DeployHost("astrid.dos.cit.tum.de", user="root")
    admin_kubeconfig = master.run(
        "cat /etc/rancher/k3s/k3s.yaml", stdout=subprocess.PIPE
    )
    print(
        "Put this in https://github.com/ls1-courses/internal-docs/tree/main/runner/astrid.kubeconfig"
    )
    print(
        admin_kubeconfig.stdout.replace(
            "https://127.0.0.1", "https://astrid.dos.cit.tum.de"
        )
    )


@task
def reset_k3s_cluster(c: Any) -> None:
    master = DeployHost("astrid.dos.cit.tum.de", user="root")
    master.run("k3s-reset-node")

    agent_hosts = [
        DeployHost(h, user="root")
        for h in ["dan.dos.cit.tum.de", "mickey.dos.cit.tum.de"]
    ]
    agents = DeployGroup(agent_hosts)
    agents.run("k3s-reset-node")

    import time

    time.sleep(15)
    master.run("k3s kubectl get nodes")
    get_k3s_kubeconfig(c)


## Mount/Reforemat code below is legacy and should be kept as util for debugging/emergency situations


def sfdisk_json(host: DeployHost, dev: str) -> List[Any]:
    out = host.run(f"sfdisk --json {dev}", stdout=subprocess.PIPE)
    data = json.loads(out.stdout)
    return data["partitiontable"]["partitions"]


def _format_disks(host: DeployHost, device: str) -> None:
    # format disk with as follow:
    # - partition 1 will be the boot partition
    # - partition 2 takes up the rest of the space and is for the system
    host.run(f"blkdiscard -f {device}")
    host.run(f"sgdisk -Z -n 1:2048:+1G -N 2 -t 1:ef00 -t 2:8304 {device}")

    partitions = sfdisk_json(host, device)
    uuid = partitions[1]["uuid"].lower()
    root_part = f"/dev/disk/by-partuuid/{uuid}"
    host.run(
        f"zpool create zroot -O acltype=posixacl -O xattr=sa -O compression=lz4 -O atime=off {root_part}"
    )

    host.run("partprobe")
    host.run("mkfs.vfat {boot} -n NIXOS_BOOT")

    # setup zfs dataset
    host.run("zfs create -o mountpoint=none zroot/root")
    host.run("zfs create -o mountpoint=none zroot/docker")
    host.run("zfs create -o mountpoint=legacy zroot/root/nixos")
    host.run("zfs create -o mountpoint=legacy zroot/root/home")


def _mount_disks(host: DeployHost, device: str) -> None:
    host.run("zpool import -af")
    # and finally mount
    host.run("mount -t zfs zroot/root/nixos /mnt")
    host.run("mkdir -p /mnt/home /mnt/boot")
    host.run("mount -t zfs zroot/root/home /mnt/home")
    host.run("mount /dev/disk/by-label/NIXOS_BOOT /mnt/boot")


@task
def format_disks(c, hosts, disk=""):
    """
    Format disks with zfs, i.e.: inv format-disks --hosts new-hostname --disk /dev/nvme0n1
    """
    for h in get_hosts(hosts):
        _format_disks(h, disk)
        _mount_disks(h, disk)
