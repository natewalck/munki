#!/usr/bin/env python3
"""Runs two builds of the admin tools on the same input and reports any difference in their
output, exit codes, or the files they leave in the repo.

Usage: compare_admin_tools.py <base bin dir> <new bin dir> <work dir> [--only TOOL] [--timing N]

makecatalogs is compared anywhere it can be built. repoclean, makepkginfo and munkiimport
are compared on macOS. Nothing outside the work dir is changed: the repos are synthetic
(see make_test_repo.py), and no preferences are written.
"""

import argparse
import hashlib
import os
import pty
import re
import resource
import select
import shutil
import statistics
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
IS_MAC = sys.platform == "darwin"


def snapshot(root, normalize=lambda name, data: data):
    """Returns {path: hash of contents} for all the files under root"""
    result = {}
    for dirpath, dirnames, filenames in os.walk(root):
        for name in dirnames:
            result[os.path.relpath(os.path.join(dirpath, name), root)] = "dir"
        for name in filenames:
            path = os.path.join(dirpath, name)
            with open(path, "rb") as fileref:
                data = normalize(name, fileref.read())
            result[os.path.relpath(path, root)] = hashlib.sha256(data).hexdigest()
    return result


def hide_creation_date(data):
    """The one thing in a pkginfo that is different each time"""
    return re.sub(rb"(<key>creation_date</key>\s*<date>)[^<]*", rb"\1", data)


def hide_disk_image_details(data):
    """Two disk images made from the same app have different hashes, and maybe sizes"""
    return re.sub(rb"(<key>installer_item_(?:hash|size)</key>\s*<\w+>)[^<]*", rb"\1", data)


def normalize_output(text):
    """Hides differences that are also there between two runs of the same build: the order
    of "Created" lines, of names in some warnings, and of keys in printed dictionaries, and
    the memory addresses, temporary folders and progress that are different each time"""
    text = re.sub(r"0x[0-9a-f]+", "0x...", hide_creation_date(text).decode("utf-8", "replace"))
    text = re.sub(r"/\S*/munki-[0-9A-F-]{36}(/[0-9A-F-]{36})?", "(temporary folder)", text)
    text = re.sub(r"\[\d+% completed\]\n?", "", text)
    # a printed dictionary can go on for several lines, up to its closing bracket
    text = re.sub(r"^WARNING: pkginfo item missing .*?\]$",
                  lambda match: "(sorted) " + " ".join(sorted(re.findall(r"\w+", match.group()))),
                  text, flags=re.MULTILINE | re.DOTALL)
    lines = text.splitlines()
    created = sorted(line for line in lines if line.startswith("Created catalogs/"))
    result = []
    for line in lines:
        if line.startswith("Created catalogs/"):
            line = created.pop(0)
        elif "UserInfo={" in line or "differ only by case" in line:
            line = "(sorted) " + " ".join(sorted(re.findall(r"\w+", line)))
        result.append(line)
    return result


class Comparison:
    def __init__(self, options):
        self.bins = {"base": options.base, "new": options.new}
        self.work = os.path.abspath(options.work)
        self.repo = os.path.join(self.work, "repo")
        self.failures = 0
        self.count = 0

    def tool(self, build, name):
        return os.path.join(os.path.abspath(self.bins[build]), name)

    def reset_repo(self, template):
        shutil.rmtree(self.repo, ignore_errors=True)
        if IS_MAC:
            subprocess.run(["cp", "-Rc", template, self.repo], check=True)
        else:
            shutil.copytree(template, self.repo)

    def compare(self, label, tool, args, template=None, stdin="", runner=None, normalize=None):
        """Runs both builds, each on a new copy of the template repo"""
        normalize = normalize or (lambda name, data: hide_creation_date(data))
        results = {}
        for build in self.bins:
            if template:
                self.reset_repo(template)
            command = [self.tool(build, tool)] + args
            if runner:
                code, out, err = runner(command)
            else:
                done = subprocess.run(command, input=stdin.encode(), capture_output=True, cwd=self.work)
                code, out, err = done.returncode, done.stdout, done.stderr
            results[build] = {
                "exit code": code,
                "stdout": normalize_output(out),
                "stderr": normalize_output(err),
                "repo": snapshot(self.repo, normalize) if template else {},
            }
        self.count += 1
        base, new = results["base"], results["new"]
        different = [key for key in base if base[key] != new[key]]
        print(f"{'FAIL' if different else 'ok  '} {tool}: {label} (exit code {base['exit code']}, "
              f"{len(base['stdout'])} + {len(base['stderr'])} lines, {len(base['repo'])} repo files)")
        if different:
            self.failures += 1
            for key in different:
                print(f"     different {key}:")
                print_difference(base[key], new[key])


def print_difference(base, new):
    if isinstance(base, dict):
        for path in sorted(set(base) | set(new)):
            if base.get(path) != new.get(path):
                print(f"       {path}: base {base.get(path)}, new {new.get(path)}")
    elif isinstance(base, list):
        import difflib
        for line in list(difflib.unified_diff(base, new, "base", "new", lineterm="", n=0))[:20]:
            print("       " + line[:300])
    else:
        print(f"       base {base}, new {new}")


def compare_makecatalogs(run, template):
    for args in [[], ["--force"], ["--skip-pkg-check"], ["--check-hashes"], ["--force", "--check-hashes"]]:
        run.compare(" ".join(args) or "no options", "makecatalogs", args + [run.repo], template)
    run.compare("--repo-url", "makecatalogs", ["--repo-url", "file://" + run.repo], template)
    run.compare("missing repo", "makecatalogs", [os.path.join(run.work, "nowhere")])
    run.compare("repo path and repo url", "makecatalogs", ["--repo-url", "file:///x", "/x"])
    run.compare("unknown plugin", "makecatalogs", ["--plugin", "Nope", run.repo], template)
    empty = os.path.join(run.work, "empty")
    os.makedirs(empty, exist_ok=True)
    run.compare("empty repo", "makecatalogs", [run.repo], empty)


def compare_repoclean(run, template):
    run.compare("answer no", "repoclean", [run.repo], template, stdin="n\n")
    run.compare("no answer", "repoclean", [run.repo], template)
    run.compare("answer yes then no", "repoclean", [run.repo], template, stdin="y\nn\n")
    run.compare("answer yes twice", "repoclean", [run.repo], template, stdin="y\ny\n")
    run.compare("--show-all, answer no", "repoclean", ["--show-all", run.repo], template, stdin="n\n")
    for keep in ["0", "1", "2", "4", "100"]:
        run.compare(f"--auto --keep {keep}", "repoclean", ["--auto", "--keep", keep, run.repo], template)
    run.compare("missing repo", "repoclean", [os.path.join(run.work, "nowhere")])


def make_installer_items(work):
    """Makes a pkg, a disk image with an app, one with a folder of apps, and one with a pkg"""
    items = os.path.join(work, "items")
    if os.path.exists(items):
        return items
    app = "/System/Applications/Calculator.app"
    folders = {name: os.path.join(items, name) for name in ["root", "app", "suite", "pkgdmg", "noapp"]}
    for folder in folders.values():
        os.makedirs(folder)
    with open(os.path.join(folders["root"], "file.txt"), "w") as fileref:
        fileref.write("hello")
    with open(os.path.join(folders["noapp"], "file.txt"), "w") as fileref:
        fileref.write("hello")
    pkg = os.path.join(items, "Test-1.2.pkg")
    subprocess.run(["pkgbuild", "--quiet", "--root", folders["root"], "--identifier", "com.example.test",
                    "--version", "1.2", "--install-location", "/tmp/munki_test", pkg], check=True)
    shutil.copy(pkg, folders["pkgdmg"])
    for target in [folders["app"], os.path.join(folders["suite"], "My Suite")]:
        os.makedirs(target, exist_ok=True)
        subprocess.run(["cp", "-R", app, os.path.join(target, "Calculator.app")], check=True)
    subprocess.run(["cp", "-R", "/System/Applications/Chess.app",
                    os.path.join(folders["suite"], "My Suite", "Chess.app")], check=True)
    for name, kind in [("app", "UDZO"), ("suite", "UDZO"), ("pkgdmg", "UDZO"), ("noapp", "UDZO"), ("app", "UDRW")]:
        output = os.path.join(items, f"{name}{'-rw' if kind == 'UDRW' else ''}.dmg")
        subprocess.run(["hdiutil", "create", "-quiet", "-srcfolder", folders[name], "-volname", f"Test {name}",
                        "-format", kind, output], check=True)
    with open(os.path.join(items, "script.sh"), "w") as fileref:
        fileref.write("#!/bin/sh\nexit 0\n")
    return items


def compare_makepkginfo(run, items):
    def item(name):
        return os.path.join(items, name)

    script = item("script.sh")
    cases = {
        "nothing to do": [],
        "pkg": [item("Test-1.2.pkg")],
        "app dmg": [item("app.dmg")],
        "writable app dmg": [item("app-rw.dmg")],
        "folder of apps dmg": [item("suite.dmg")],
        "pkg dmg": [item("pkgdmg.dmg")],
        "pkg dmg with --pkgname": ["--pkgname", "Test-1.2.pkg", item("pkgdmg.dmg")],
        "dmg with nothing to install": [item("noapp.dmg")],
        "dmg with --itemname": ["--itemname", "Calculator.app", item("app.dmg")],
        "dmg with --itemname folder": ["--itemname", "My Suite", item("suite.dmg")],
        "dmg with --itemname app in folder": ["--itemname", "My Suite/Chess.app", item("suite.dmg")],
        "dmg with missing --itemname": ["--itemname", "Nope.app", item("app.dmg")],
        "app dmg destination options": [
            "--destinationpath", "/Applications/Utilities", "--destinationitemname", "Calc.app",
            "--owner", "root", "--group", "admin", "--mode", "go-w", item("app.dmg")],
        "folder destination options": [
            "--destinationpath", "/Applications/Utilities", "--destinationitemname", "Renamed",
            "--owner", "root", "--group", "admin", "--mode", "go-w", item("suite.dmg")],
        "uninstaller": ["--uninstalleritem", item("app.dmg"), item("Test-1.2.pkg")],
        "missing uninstaller": ["--uninstalleritem", "/nowhere.pkg", item("Test-1.2.pkg")],
        "missing item": ["/nowhere.pkg"],
        "unsupported item": [script],
        "bundle-style item": [item("root")],
        "installer type given for a pkg": ["--installer-type", "copy_from_dmg", item("Test-1.2.pkg")],
        "nopkg": ["--nopkg", "--name", "Nothing", "--pkgvers", "1.0"],
        "scripts": sum([[f"--{name}_script", script] for name in [
            "installcheck", "uninstallcheck", "preinstall", "postinstall", "preuninstall", "postuninstall",
            "uninstall", "version"]], []),
        "missing script": ["--preinstall_script", "/nowhere.sh"],
        "installs files": ["-f", "/System/Applications/Calculator.app/", "-f", "/etc/hosts", "-f", "/nowhere",
                           "-f", "/System/Library/CoreServices/SystemVersion.plist",
                           "-f", "/System/Library/Frameworks/Foundation.framework"],
        "everything else": [
            "--displayname", "Display", "--description", script, "--name", "Name", "--pkgvers", "3.0",
            "--RestartAction", "RequireRestart", "--uninstall_method", "none", "--catalog", "a", "--catalog", "b",
            "--category", "Cat", "--developer", "Dev", "--icon_name", "icon", "--notes", "plain notes",
            "--autoremove", "--OnDemand", "--minimum_munki_version", "6.0", "--minimum_os_version", "12.0",
            "--maximum_os_version", "99.0", "--supported_architecture", "arm64", "--update_for", "X",
            "--requires", "Y", "--blocking_application", "Z", "--unattended_install", "--unattended_uninstall",
            "--force_install_after_date", "2030-01-01T12:00:00Z", "--installer_environment", "A=B",
            item("Test-1.2.pkg")],
        "deployment": ["--deployment-start", "2030-01-01T12:00:00Z", "--deployment-percent-per-day", "10",
                       item("Test-1.2.pkg")],
        "help": ["--help"],
    }
    for label, args in cases.items():
        run.compare(label, "makepkginfo", args)


def answer_prompts(answers):
    """Returns a runner that plays the part of an admin at a terminal. `answers` maps the
    end of a prompt to what to type; any other prompt gets a return."""
    def runner(command):
        pid, terminal = pty.fork()
        if pid == 0:
            os.environ["TERM"] = "dumb"
            os.execv(command[0], command)
        output, pending = b"", b""
        deadline = time.time() + 120
        while time.time() < deadline:
            ready, _, _ = select.select([terminal], [], [], 0.4)
            if ready:
                try:
                    data = os.read(terminal, 65536)
                except OSError:
                    break
                if not data:
                    break
                output += data
                pending += data
                continue
            # it has been quiet for a while. Is it waiting for an answer?
            last_line = pending.decode("utf-8", "replace").replace("\r", "\n").rstrip(" \n").split("\n")[-1]
            if re.search(r"(\[y/N\]:?|y/N\]|: ?\S.*|:)\s*$", last_line):
                reply = next((text for prompt, text in answers.items() if prompt in last_line), "")
                os.write(terminal, reply.encode() + b"\n")
                pending = b""
        else:
            os.kill(pid, 9)
            print("     timed out waiting after:", pending[-200:])
        _, status = os.waitpid(pid, 0)
        os.close(terminal)
        # what readline draws depends on timing, so leave out the lines it draws
        text = output.replace(b"\r\n", b"\n")
        lines = [line for line in text.split(b"\n") if not re.search(
            rb"\r|\x08|\x1b|^ *(Item name|Display name|Description|Version|Category|Developer|"
            rb"Unattended (un)?install|Catalogs|Upload item to subdirectory):", line)]
        return os.waitstatus_to_exitcode(status), b"\n".join(lines), b""
    return runner


def compare_munkiimport(run, items, template):
    def item(name):
        return os.path.join(items, name)

    url = ["--repo-url", "file://" + run.repo]
    quiet = url + ["--nointeractive"]
    icon = "/System/Applications/Calculator.app/Contents/Resources/AppIcon.icns"
    for label, args in {
        "no item": url,
        "missing item": quiet + ["/nowhere.pkg"],
        "pkg": quiet + [item("Test-1.2.pkg")],
        "pkg in a subdirectory": quiet + ["--subdirectory", "sub/dir", item("Test-1.2.pkg")],
        "extract icon from dmg": quiet + ["--extract-icon", item("app.dmg")],
        "extract icon from folder of apps": quiet + ["--extract-icon", item("suite.dmg")],
        "extract icon from pkg": quiet + ["--extract-icon", item("Test-1.2.pkg")],
        "icon path": quiet + ["--icon-path", icon, item("app.dmg")],
        "rebuild catalogs": quiet + ["--rebuild-catalogs", item("Test-1.2.pkg")],
        "uninstaller": quiet + ["--uninstalleritem", item("app.dmg"), item("Test-1.2.pkg")],
        "missing repo": ["--repo-url", "file:///nowhere", "--nointeractive", item("Test-1.2.pkg")],
    }.items():
        run.compare(label, "munkiimport", args, template)

    run.compare("app that needs a disk image", "munkiimport", quiet + [item("app/Calculator.app")], template,
                normalize=lambda name, data: b"" if name.endswith(".dmg")
                else hide_disk_image_details(hide_creation_date(data)))

    # a repo that already has the item, to use as a template
    existing = os.path.join(run.work, "existing")
    if not os.path.exists(existing):
        run.reset_repo(template)
        subprocess.run([run.tool("base", "munkiimport")] + quiet + [
            "--subdirectory", "old/place", "--rebuild-catalogs", "--category", "Old category", "--displayname",
            "Old display", "--unattended_install", "--requires", "Other", item("Test-1.2.pkg")],
            input=b"", capture_output=True, check=True)
        shutil.copytree(run.repo, existing)
    yes_to_import = {"Import this item?": "y", "Use this directory?": "y"}
    for label, repo, name, answers in [
        ("accept everything", template, "Test-1.2.pkg", yes_to_import),
        ("don't import", template, "Test-1.2.pkg", {}),
        ("identical item, don't import", existing, "Test-1.2.pkg", {}),
        ("identical item as a template, rebuild catalogs", existing, "Test-1.2.pkg", {
            **yes_to_import, "Import this item anyway?": "y", "as a template": "y", "Rebuild catalogs?": "y"}),
        ("identical item, not as a template", existing, "Test-1.2.pkg", {
            **yes_to_import, "Import this item anyway?": "y"}),
        ("create an icon", template, "app.dmg", {**yes_to_import, "product icon?": "y"}),
    ]:
        run.compare(f"interactive, {label}", "munkiimport", url + [item(name)], repo, runner=answer_prompts(answers))

    # already in the repo, so there's nothing to copy
    in_repo = os.path.join(run.work, "in_repo")
    if not os.path.exists(in_repo):
        shutil.copytree(template, in_repo)
        os.makedirs(os.path.join(in_repo, "pkgs/here"))
        shutil.copy(item("Test-1.2.pkg"), os.path.join(in_repo, "pkgs/here"))
    run.compare("interactive, item already in the repo", "munkiimport",
                url + [os.path.join(run.repo, "pkgs/here/Test-1.2.pkg")], in_repo,
                runner=answer_prompts(yes_to_import))


def compare_speed(run, count, items):
    """Alternates builds, so that other work on the machine affects both"""
    template = make_repo(run.work, f"timing{items}", items, 300)
    run.reset_repo(template)
    for tool, args in [("makecatalogs", [run.repo]), ("makecatalogs", ["--check-hashes", run.repo]),
                       ("repoclean", ["--keep", "100", run.repo])]:
        if not os.path.exists(run.tool("new", tool)):
            continue
        times = {build: [] for build in run.bins}
        cpu = {build: [] for build in run.bins}
        memory = {}
        for _ in range(count):
            for build in run.bins:
                before = resource.getrusage(resource.RUSAGE_CHILDREN)
                start = time.time()
                process = subprocess.Popen([run.tool(build, tool)] + args, stdin=subprocess.DEVNULL,
                                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                _, _, usage = os.wait4(process.pid, 0)
                times[build].append(time.time() - start)
                cpu[build].append(usage.ru_utime + usage.ru_stime)
                scale = 1 if IS_MAC else 1024
                memory[build] = max(memory.get(build, 0), usage.ru_maxrss * scale / 1e6)
        print(f"{tool} {' '.join(args[:-1])}, {items} items, {count} runs each:")
        for build in run.bins:
            print(f"  {build:4}  median {statistics.median(times[build]):6.2f}s  best {min(times[build]):6.2f}s  "
                  f"CPU {statistics.median(cpu[build]):6.2f}s  memory {memory[build]:5.0f} MB")
    print("load average:", os.getloadavg())


def make_repo(work, name, items, icons):
    path = os.path.join(work, name)
    if not os.path.exists(path):
        subprocess.run([sys.executable, os.path.join(HERE, "make_test_repo.py"), path,
                        "--items", str(items), "--icons", str(icons)], check=True)
    return path


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("base")
    parser.add_argument("new")
    parser.add_argument("work")
    parser.add_argument("--only", choices=["makecatalogs", "repoclean", "makepkginfo", "munkiimport"])
    parser.add_argument("--timing", type=int, default=0, metavar="N", help="only compare speed, with N runs each")
    parser.add_argument("--items", type=int, default=8000, help="pkginfo items in the repo used for --timing")
    options = parser.parse_args()
    run = Comparison(options)
    os.makedirs(run.work, exist_ok=True)
    if options.timing:
        compare_speed(run, options.timing, options.items)
        return 0

    template = make_repo(run.work, "template", 300, 20)
    wanted = [options.only] if options.only else (
        ["makecatalogs", "repoclean", "makepkginfo", "munkiimport"] if IS_MAC else ["makecatalogs"])
    if "makecatalogs" in wanted:
        compare_makecatalogs(run, template)
    if "repoclean" in wanted:
        compare_repoclean(run, template)
    if "makepkginfo" in wanted:
        compare_makepkginfo(run, make_installer_items(run.work))
    if "munkiimport" in wanted:
        compare_munkiimport(run, make_installer_items(run.work), template)
    print(f"{run.count} comparisons, {run.failures} with differences")
    return 1 if run.failures else 0


if __name__ == "__main__":
    sys.exit(main())
