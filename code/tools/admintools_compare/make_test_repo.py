#!/usr/bin/env python3
"""Makes a synthetic Munki repo for comparing builds of the admin tools.

Usage: make_test_repo.py <new repo dir> [--items N] [--icons N]

The repo has N ordinary pkginfo items plus a set of unusual ones: unknown keys, notes and
_metadata, wrong types, missing and differently-cased pkgs, bad plists, binary plists,
deployments, and catalog names that differ only by case.
The same arguments always make the same repo.
"""

import argparse
import datetime
import hashlib
import os
import plistlib
import random

DATE = datetime.datetime(2026, 1, 2, 3, 4, 5)


def write(root, path, data):
    path = os.path.join(root, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as fileref:
        fileref.write(data)


def plist(obj, binary=False):
    return plistlib.dumps(obj, fmt=plistlib.FMT_BINARY if binary else plistlib.FMT_XML)


def ordinary_item(rng, name, version, pkg, pkg_data):
    """A pkginfo about the size of a typical one"""
    return {
        "_metadata": {"created_by": "test", "creation_date": DATE, "munki_version": "7.5.0"},
        "autoremove": False,
        "catalogs": ["production", "testing"] if rng.random() < 0.7 else ["testing"],
        "category": rng.choice(["Utilities", "Productivity", "Développement"]),
        "description": f"{name} & <b>friends</b> — " + "Lorem ipsum dolor sit amet. " * rng.randint(3, 20),
        "developer": "Ex\u00e4mple",
        "display_name": name.replace("-", " "),
        "installer_item_hash": hashlib.sha256(pkg_data).hexdigest(),
        "installer_item_location": pkg,
        "installer_item_size": rng.randint(1, 500000),
        "installs": [
            {
                "CFBundleIdentifier": f"com.example.{name}.{index}",
                "CFBundleShortVersionString": version,
                "path": f"/Applications/{name}/{index}.app",
                "type": "application",
                "version_comparison_key": "CFBundleShortVersionString",
            }
            for index in range(rng.randint(1, 6))
        ],
        "minimum_os_version": "12.0",
        "name": name,
        "postinstall_script": "#!/bin/sh\n" + "echo 'hello' && exit 0\n" * rng.randint(0, 40),
        "receipts": [
            {"installed_size": 1234, "packageid": f"com.example.{name}.pkg{index}", "version": version}
            for index in range(rng.randint(1, 4))
        ],
        "unattended_install": True,
        "uninstall_method": "removepackages",
        "uninstallable": True,
        "version": version,
    }


def unusual_items(good_pkg, good_hash, case_sensitive):
    """(filename, bytes) for each unusual pkginfo"""
    def item(name, **changes):
        result = {
            "name": name,
            "version": "1.0",
            "catalogs": ["testing"],
            "installer_item_location": good_pkg,
            "installer_item_hash": good_hash,
        }
        result.update(changes)
        return {key: value for key, value in result.items() if value is not None}

    items = {
        "unknown_keys": item(
            "UnknownKeys", zz_custom={"nested": [1, 2.5, True, DATE, b"\x00\x01data"], "empty": {}},
            another_key=[], real=0.1, big=2**63, negative=-5, blank="", text="a\ttab ]]> \"quotes\" 日本語"),
        "private_keys": item("PrivateKeys", notes="secret notes", _private="x", _metadata={"a": 1},
                             nested={"_kept": 1, "notes": "kept"}),
        "string_requires": item("StringRequires", requires="UnknownKeys-1.0", update_for="PrivateKeys"),
        "array_requires": item("ArrayRequires", requires=["UnknownKeys", "Item1-1.0"], update_for=["Item2"]),
        "no_name": item(None),
        "name_not_string": item(17),
        "version_not_string": item("VersionNotString", version=1.5),
        "no_version": item("NoVersion", version=None),
        "no_catalogs": item("NoCatalogs", catalogs=None),
        "empty_catalogs": item("EmptyCatalogs", catalogs=[]),
        "string_catalogs": item("StringCatalogs", catalogs="testing"),
        "mixed_catalogs": item("MixedCatalogs", catalogs=["testing", 5]),
        "repeated_catalogs": item("RepeatedCatalogs", catalogs=["testing", "testing", "all"]),
        "case_catalog": item("CaseCatalog", catalogs=["Testing" if case_sensitive else "CaseTesting", "Ünïcode catalog"]),
        "missing_pkg": item("MissingPkg", installer_item_location="nope/missing.pkg"),
        "case_pkg": item("CasePkg", installer_item_location=good_pkg.upper()),
        "empty_pkg": item("EmptyPkg", installer_item_location=""),
        "no_pkg": item("NoPkg", installer_item_location=None),
        "wrong_hash": item("WrongHash", installer_item_hash="0" * 64),
        "uninstaller": item("Uninstaller", uninstaller_item_location=good_pkg),
        "uninstaller_case": item("UninstallerCase", uninstaller_item_location=good_pkg.upper()),
        "uninstaller_missing": item("UninstallerMissing", uninstaller_item_location="gone.pkg"),
        "uninstaller_empty": item("UninstallerEmpty", uninstaller_item_location=""),
        "nopkg": item("NoPkgType", installer_type="nopkg", installer_item_location=None),
        "package_url": item("PackageURL", PackageCompleteURL="https://example.com/a.pkg", installer_item_location=None),
        "bad_low_data": item("BadLowData", download_on_low_data="sometimes"),
        "bad_deployment": item("BadDeployment", deployment={"nonsense": True}),
        "deployment_string": item("DeploymentString", deployment="soon"),
        "name with spaces é": item("Spaces é"),
        # versions repoclean must not delete, though newer ones exist
        "manifest_version": item("Item2", version="0.0.1"),
        "required_version": item("Item1", version="1.0", catalogs=["testing", "production"]),
    }
    files = [(name + ".plist", plist(value)) for name, value in items.items()]
    files += [
        ("binary", plist(item("Binary", data=b"abc", when=DATE), binary=True)),
        ("root_is_array.plist", plist(["name"])),
        ("not_a_plist.plist", b"this is not a plist <<<"),
        ("empty.plist", b""),
        ("truncated.plist", plist(item("Truncated"))[:200]),
        (".hidden.plist", plist(item("Hidden"))),
    ]
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("repo")
    parser.add_argument("--items", type=int, default=500)
    parser.add_argument("--icons", type=int, default=50)
    parser.add_argument("--versions", type=int, default=5, help="versions of each item")
    options = parser.parse_args()
    if os.path.exists(options.repo):
        parser.error(f"{options.repo} already exists")
    rng = random.Random(7)
    repo = options.repo

    for index in range(options.items):
        name = f"Item{index // options.versions}"
        version = f"{index % options.versions + 1}.0"
        folder = f"{'apps' if index % 3 else 'utils/deep'}/{name}"
        pkg = f"{folder}/{name}-{version}.pkg"
        data = rng.randbytes(256)
        write(repo, f"pkgs/{pkg}", data)
        write(repo, f"pkgsinfo/{folder}/{name}-{version}.plist", plist(ordinary_item(rng, name, version, pkg, data)))

    write(repo, "pkgs/special/Good-1.0.pkg", b"good")
    write(repo, "pkgs/special/Orphan-1.0.pkg", b"orphan")
    good_hash = hashlib.sha256(b"good").hexdigest()
    # on a case-insensitive disk, upstream's makecatalogs writes "testing" and "Testing" to the
    # same file in a random order, so there's nothing to compare
    case_sensitive = not os.path.exists(os.path.join(repo, "PKGS"))
    for name, data in unusual_items("special/Good-1.0.pkg", good_hash, case_sensitive):
        write(repo, f"pkgsinfo/special/{name}", data)

    for index in range(options.icons):
        write(repo, f"icons/Item{index}.png", rng.randbytes(20000))

    write(repo, "catalogs/stale", plist([]))
    write(repo, "manifests/site_default", plist({
        "catalogs": ["production"],
        "managed_installs": ["Item1", "Item2-0.0.1", "StringRequires"],
        "optional_installs": ["Item3"],
        "conditional_items": [{"condition": "TRUEPREDICATE", "managed_uninstalls": ["Item4-1.0"]}],
    }))
    write(repo, "manifests/broken", b"not a plist")


if __name__ == "__main__":
    main()
