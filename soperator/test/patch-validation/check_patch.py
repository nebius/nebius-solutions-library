#!/usr/bin/env python3
"""Check Terraform inputs, GPU workers and Helm releases against a published recipe."""

import argparse
import hashlib
import json
import os
import re
import sys
from pathlib import Path


NODE_GROUP = "nebius_mk8s_v1_node_group"
GPU_WORKER = f"module.k8s.{NODE_GROUP}.worker_v2[0]"
HELM_RELEASES = ("soperator_fluxcd_cm", "soperator_fluxcd_ad_hoc_cm", "soperator_fluxcd_bootstrap")
HELM_IDENTITY = ("name", "namespace", "repository", "chart")
HELM_FLAGS = ("force_update", "replace", "recreate_pods")
NODE_VERSION = re.compile(r"^.+-nebius-node\.([0-9]+)$")
RECIPE_LINE = re.compile(r"soperator\D*([0-9]+)\.([0-9]+)", re.IGNORECASE)


def select_release(releases, branch):
    match = re.fullmatch(r"soperator-release-([0-9]+)\.([0-9]+)", branch)
    if not match:
        raise ValueError("expected branch soperator-release-MAJOR.MINOR")
    if not isinstance(releases, list):
        raise ValueError("expected a flattened JSON list of GitHub releases")
    major, minor = (int(value) for value in match.groups())
    candidates = []
    for release in releases:
        if not isinstance(release, dict):
            raise ValueError("expected GitHub release objects")
        if not all(isinstance(release.get(key), bool) for key in ("draft", "prerelease")) or "published_at" not in release:
            raise ValueError("missing GitHub release publication status")
        if release["draft"] or release["prerelease"] or release["published_at"] is None:
            continue
        tag = release.get("tag_name")
        if not isinstance(tag, str) or not tag:
            raise ValueError("missing tag_name for a published GitHub release")
        version = re.fullmatch(r"soperator-v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-(0|[1-9][0-9]*)", tag)
        if version:
            release_major, release_minor, patch, recipe = map(int, version.groups())
            if (release_major, release_minor) == (major, minor):
                candidates.append(((patch, recipe), tag))
            continue
        # A tag format change must not exempt an existing line or select an older baseline.
        labels = [tag, release.get("name") or ""]
        labels.extend(asset.get("name", "") for asset in release.get("assets", []))
        identifiers = [value for value in labels if value.lower().startswith("soperator")]
        lines = {tuple(map(int, m.groups())) for value in identifiers if (m := RECIPE_LINE.match(value))}
        if identifiers and (not lines or (major, minor) in lines):
            raise ValueError(f"unrecognized published recipe tag {tag!r} while selecting {branch}, "
                             "expected soperator-vMAJOR.MINOR.PATCH-REVISION")
    return max(candidates)[1] if candidates else ""


def load_plans(path):
    """Read verbose Terraform test JSON, retaining plans by their run names."""
    path = Path(path)
    plans = {}
    with path.open() as stream:
        for line in stream:
            if not line.strip():
                continue
            try:
                message = json.loads(line)
            except json.JSONDecodeError as error:
                raise ValueError(f"invalid Terraform JSON in {path.name}: {error.msg}") from error
            if not isinstance(message, dict):
                raise ValueError(f"expected Terraform JSON objects in {path.name}")
            if message.get("@level") == "error" or message.get("test_summary", {}).get("status") in {"fail", "error"}:
                raise ValueError(f"Terraform reported a failed test in {path.name}")
            if message.get("type") != "test_plan":
                continue
            name, plan = message.get("@testrun"), message.get("test_plan")
            if not name or not isinstance(plan, dict) or not isinstance(plan.get("resource_changes"), list):
                raise ValueError(f"incomplete Terraform test plan in {path.name}")
            if name in plans:
                raise ValueError(f"duplicate Terraform test plan {name} in {path.name}")
            version = plan.get("plan_format_version")
            if not isinstance(version, str) or version.split(".")[0] != "1":
                raise ValueError(f"unsupported Terraform plan format {version!r}")
            plans[name] = plan
    if not plans:
        raise ValueError(f"no verbose Terraform test plans found in {path.name}")
    return plans


def resources(plan):
    result = {}
    for resource in plan.get("resource_changes", []):
        if resource.get("mode", "managed") != "managed":
            continue
        address = resource.get("address")
        if not address or address in result:
            raise ValueError("missing or duplicate Terraform resource address")
        result[address] = resource
    return result


def known_value(resource, *path):
    value = resource.get("change", {}).get("after")
    unknown = resource.get("change", {}).get("after_unknown", {})
    for index, key in enumerate(path):
        if isinstance(unknown, dict):
            unknown = unknown.get(key, False)
        if unknown is True:
            raise ValueError(f"{resource['address']}: unknown planned field {'.'.join(path)}")
        if unknown is not False and not isinstance(unknown, dict):
            raise ValueError(f"{resource['address']}: invalid after_unknown for {'.'.join(path)}")
        if not isinstance(value, dict) or key not in value:
            raise ValueError(f"{resource['address']}: missing planned field {'.'.join(path[:index + 1])}")
        value = value[key]
    return value


def driver_selection(resource):
    settings = known_value(resource, "template", "gpu_settings")
    if settings is None:
        return False, None
    if not isinstance(settings, dict):
        raise ValueError(f"{resource['address']}: invalid planned GPU settings")
    preset = known_value(resource, "template", "gpu_settings", "drivers_preset")
    if not isinstance(preset, str) or not preset.strip():
        raise ValueError(f"{resource['address']}: expected a nonempty template.gpu_settings.drivers_preset")
    return True, preset


def node_version(resource):
    version = known_value(resource, "version")
    match = NODE_VERSION.fullmatch(version) if isinstance(version, str) else None
    if not match:
        raise ValueError(f"{resource['address']}: unsupported MK8s node version {version!r}, "
                         "expected <kubernetes-version>-nebius-node.<number>")
    return version, match[1]


def compare_gpu_plans(before, after):
    errors, warnings = [], []
    if "gpu_node" not in before or "gpu_node" not in after:
        return ["Missing gpu_node Terraform test plan; GPU driver selection was not checked"], warnings
    old = {key: value for key, value in resources(before["gpu_node"]).items() if value.get("type") == NODE_GROUP}
    new = {key: value for key, value in resources(after["gpu_node"]).items() if value.get("type") == NODE_GROUP}
    if GPU_WORKER not in old or GPU_WORKER not in new:
        errors.append(f"The gpu_node fixture must plan {GPU_WORKER} in both recipes")
    for address in sorted(old.keys() | new.keys()):
        if address not in old or address not in new:
            errors.append(f"{address}: GPU fixture node-group inventory changed; driver selection cannot be matched")
            continue
        if any(not isinstance(resource.get("change", {}).get("after"), dict) for resource in (old[address], new[address])):
            errors.append(f"{address}: GPU fixture has no planned node-group values")
            continue
        try:
            selection_before, selection_after = driver_selection(old[address]), driver_selection(new[address])
            if selection_before != selection_after:
                errors.append(f"{address}: GPU driver preset or preinstalled-driver mode changed")
            version_before, image_before = node_version(old[address])
            version_after, image_after = node_version(new[address])
            if image_before != image_after and selection_before == selection_after:
                warnings.append((
                    f"{address}: MK8s node image changed from {version_before} to {version_after}. "
                    "Verify the bundled GPU driver because the preset does not identify the exact driver binary.",
                    (version_before, version_after, selection_before),
                ))
        except ValueError as error:
            errors.append(str(error))
    return errors, warnings


def helm_releases(plans, label):
    if "helm_values" not in plans:
        raise ValueError(f"{label}: missing helm_values Terraform test plan")
    releases = {}
    for address, resource in resources(plans["helm_values"]).items():
        name = resource.get("name")
        if resource.get("type") != "helm_release" or not address.startswith("module.slurm.") or name not in HELM_RELEASES:
            continue
        if name in releases:
            raise ValueError(f"{label}: duplicate planned Helm release {name}")
        values = {}
        for field in (*HELM_IDENTITY, "version", *HELM_FLAGS):
            value = known_value(resource, field)
            if field in HELM_FLAGS:
                if value is not None and not isinstance(value, bool):
                    raise ValueError(f"{label}: {address}.{field} must be a boolean or null")
            elif not isinstance(value, str) or not value.strip():
                raise ValueError(f"{label}: {address}.{field} must be a nonempty string")
            values[field] = value
        releases[name] = values
    missing = set(HELM_RELEASES) - releases.keys()
    if missing:
        raise ValueError(f"{label}: missing planned Helm releases: {', '.join(sorted(missing))}")
    return releases


def compare_helm_plans(before, after):
    old, new = helm_releases(before, "baseline"), helm_releases(after, "candidate")
    errors = []
    for name in HELM_RELEASES:
        for field in HELM_IDENTITY:
            if old[name][field] != new[name][field]:
                errors.append(f"Terraform Helm release {name} changed {field}")
        for flag in HELM_FLAGS:
            if new[name][flag] is True and old[name][flag] is not True:
                errors.append(f"Terraform Helm release {name} enabled {flag}")
        if old[name]["chart"] == "raw" and old[name]["version"] != new[name]["version"]:
            errors.append(f"Terraform Helm release {name} changed raw chart version")
    return errors


def load_interface(path, *, allow_removals=False):
    document = json.loads(Path(path).read_text())
    if not isinstance(document, dict) or not isinstance(document.get("variables"), dict):
        raise ValueError(f"{path}: expected terraform-config-inspect JSON with variable declarations")
    if any(diagnostic.get("severity") == "error" for diagnostic in document.get("diagnostics", [])):
        raise ValueError(f"{path}: terraform-config-inspect reported configuration errors")
    variables = document["variables"]
    if not variables:
        raise ValueError(f"{path}: terraform-config-inspect returned no input variables")
    for name, variable in variables.items():
        if not isinstance(variable, dict) or not isinstance(variable.get("required"), bool):
            raise ValueError(f"{path}: missing requiredness in variable declaration {name}")
        if "type" in variable and (not isinstance(variable["type"], str) or not variable["type"].strip()):
            raise ValueError(f"{path}: invalid type in variable declaration {name}")

    # The baseline also serves as the self-validation input. Only the candidate
    # can drop a known variable and have that removal reported for review.
    for name in ("platform_driver_presets", "use_preinstalled_gpu_drivers"):
        if name not in variables:
            if allow_removals:
                continue
            raise ValueError(f"{path}: missing GPU input {name}")
        if variables[name]["required"]:
            continue
        default = variables[name].get("default")
        if name == "use_preinstalled_gpu_drivers":
            if not isinstance(default, bool):
                raise ValueError(f"{path}: expected a boolean default for {name}")
            continue
        if not isinstance(default, dict):
            raise ValueError(f"{path}: expected a map default for {name}")
        if not allow_removals and not any(key.startswith("gpu-") for key in default):
            raise ValueError(f"{path}: expected GPU defaults in {name}")
        for platform, preset in default.items():
            if platform.startswith("gpu-") and (not isinstance(preset, str) or not preset.strip()):
                raise ValueError(f"{path}: invalid {name} default for {platform}")
    return variables


def input_type(variable):
    return re.sub(r"\s+", "", variable.get("type", "any"))


def compare_interfaces(before, after):
    warnings = []
    for name in sorted(before.keys() - after.keys()):
        previous = before[name]
        warnings.append((
            f"Terraform input {name} was removed or renamed. Verify that existing configurations still work.",
            (name, input_type(previous), previous["required"], previous.get("default")),
        ))
    for name in sorted(after):
        current = after[name]
        if name not in before:
            if current["required"]:
                warnings.append((
                    f"New Terraform input {name} is required. Verify that existing installations supply it.",
                    (name, input_type(current)),
                ))
            continue
        previous = before[name]
        if not previous["required"] and current["required"]:
            warnings.append((
                f"Terraform input {name} became required. Check installations that relied on its default.",
                (name, previous.get("default"), input_type(current)),
            ))
        old_type, new_type = input_type(previous), input_type(current)
        if old_type != new_type and new_type != "any":
            warnings.append((
                f"Terraform input {name} changed type. Verify that existing values are still accepted.",
                (old_type, new_type),
            ))
        if previous["required"] or current["required"]:
            continue
        if name == "platform_driver_presets":
            for platform, preset in sorted(previous["default"].items()):
                if platform.startswith("gpu-") and current["default"].get(platform) != preset:
                    warnings.append((
                        f"Default GPU driver preset changed or disappeared for {platform}. "
                        "Verify driver compatibility for workers using the default.",
                        (platform, preset, current["default"].get(platform)),
                    ))
        if name == "use_preinstalled_gpu_drivers" and previous["default"] != current["default"]:
            warnings.append((
                f"Default GPU driver deployment mode changed through {name}. "
                "Verify driver compatibility for workers using the default.",
                (previous["default"], current["default"]),
            ))
    return warnings


def annotation(kind, message):
    message = message.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
    # The workflow captures baseline stdout as the tag.
    print(f"::{kind}::{message}", file=sys.stderr if kind == "error" else sys.stdout)


def review_warning(message, change):
    annotation("warning", message)
    if path := os.environ.get("PATCH_REVIEW_FILE"):
        # Identify the actual change across pushes without publishing Terraform values.
        digest = hashlib.sha256(json.dumps(change, sort_keys=True).encode()).hexdigest()
        with Path(path).open("a") as output:
            print(json.dumps({"message": message, "digest": digest}), file=output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    baseline = commands.add_parser("baseline")
    baseline.add_argument("branch")
    compare = commands.add_parser("compare")
    compare.add_argument("before")
    compare.add_argument("after")
    compare.add_argument("--before-interface", required=True, help="baseline terraform-config-inspect --json output")
    compare.add_argument("--after-interface", required=True, help="candidate terraform-config-inspect --json output")
    args = parser.parse_args()
    try:
        if args.command == "baseline":
            print(select_release(json.load(sys.stdin), args.branch))
            return 0
        before, after = load_plans(args.before), load_plans(args.after)
        errors, warnings = compare_gpu_plans(before, after)
        errors.extend(compare_helm_plans(before, after))
        warnings.extend(compare_interfaces(
            load_interface(args.before_interface), load_interface(args.after_interface, allow_removals=True),
        ))
        for message, change in warnings:
            review_warning(message, change)
        for message in errors:
            annotation("error", message)
        if warnings and not errors:
            print(f"Terraform checks passed with {len(warnings)} finding(s) for compatibility review.")
        elif not errors:
            print("Terraform input, GPU worker and Helm release checks passed.")
        return int(bool(errors))
    except (OSError, ValueError, TypeError, AttributeError) as error:
        action = "Select published recipe baseline" if args.command == "baseline" else "Compare recipe patch compatibility"
        annotation("error", f"{action}: {error}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
