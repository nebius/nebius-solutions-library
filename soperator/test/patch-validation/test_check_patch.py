import copy
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import check_patch


def release(tag, **kwargs):
    return {"tag_name": tag, "draft": False, "prerelease": False, "published_at": "2026-01-01T00:00:00Z", **kwargs}


def gpu_plan():
    return {"gpu_node": {"plan_format_version": "1.2", "resource_changes": [{
        "address": "module.k8s.nebius_mk8s_v1_node_group.worker_v2[0]",
        "mode": "managed",
        "type": check_patch.NODE_GROUP,
        "change": {
            "actions": ["create"],
            "after": {
                "version": "1.36-nebius-node.82",
                "template": {
                    "gpu_settings": {"drivers_preset": "cuda13.0"},
                    "resources": {"platform": "gpu-h100-sxm", "preset": "8gpu-128vcpu-1600gb"},
                    "max_pods": 32,
                },
            },
            "after_unknown": {"id": True, "status": True, "template": {"gpu_cluster": True}},
        },
    }]}}


def variable(type_name="string", required=False, default=None):
    return {"type": type_name, "required": required, "default": default}


class BaselineTests(unittest.TestCase):
    def test_selects_numeric_patch_then_recipe_version(self):
        releases = [release(tag) for tag in ["soperator-v5.0.2-10", "soperator-v5.0.10-1", "soperator-v5.0.10-2", "soperator-v5.1.99-1", "main-v2026-01-01"]]
        self.assertEqual(check_patch.select_release(releases, "soperator-release-5.0"), "soperator-v5.0.10-2")

    def test_first_release_ignores_unpublished_prereleases_and_unrelated_tags(self):
        releases = [
            release("soperator-v5.0.2-1", draft=True),
            release("soperator-v5.0.3-1-rc", prerelease=True),
            release("soperator-v5.0.4-1", published_at=None),
            release("soperator-v5.01.1-r2"),
            release("soperator-v15.0.1-r2"),
            release("soperator-v1.14.12"),
            release("other-v5.0.1-1"),
        ]
        self.assertEqual(check_patch.select_release(releases, "soperator-release-5.0"), "")
        self.assertEqual(check_patch.select_release([], "soperator-release-5.0"), "")

    def test_unrecognized_published_recipe_cannot_be_skipped(self):
        for item in [
            release("soperator-v5.0.1"),
            release("soperator-v5.0.1-r2"),
            release("soperator-v5.0.06-1"),
            release("soperator-latest"),
            release("new-format", name="Soperator Terraform recipe v5.0.1-1"),
            release("new-format", assets=[{"name": "soperator-tf-5.0.1-1.tar.gz"}]),
        ]:
            for others in [[], [release("soperator-v5.0.0-1")]]:
                with self.subTest(item=item, others=others), self.assertRaisesRegex(ValueError, "published recipe tag"):
                    check_patch.select_release(others + [item], "soperator-release-5.0")

    def test_baseline_error_is_visible_when_workflow_captures_stdout(self):
        result = subprocess.run(
            [sys.executable, "-B", check_patch.__file__, "baseline", "soperator-release-5.0"],
            input=json.dumps([release("soperator-v5.0.1-r2")]), capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout, "")
        self.assertIn("::error::", result.stderr)
        self.assertIn("soperator-v5.0.1-r2", result.stderr)

    def test_rejects_nonrelease_branch_and_unflattened_input(self):
        for releases, branch in [([], "main"), ({}, "soperator-release-5.0"), ([[]], "soperator-release-5.0"),
                                 ([{}], "soperator-release-5.0"), ([release("")], "soperator-release-5.0")]:
            with self.subTest(branch=branch, releases=releases), self.assertRaises(ValueError):
                check_patch.select_release(releases, branch)


class PlanTests(unittest.TestCase):
    def setUp(self):
        self.before = gpu_plan()
        self.after = copy.deepcopy(self.before)
        self.resource = self.after["gpu_node"]["resource_changes"][0]

    def test_unchanged_and_ordinary_node_changes_pass(self):
        self.resource["change"]["after"]["template"]["max_pods"] = 64
        self.resource["change"]["after"]["strategy"] = {"max_unavailable": {"percent": 25}}
        self.assertEqual(check_patch.compare_gpu_plans(self.before, self.after), ([], []))

    def test_preset_and_deployment_mode_changes_fail(self):
        for settings in [{"drivers_preset": "cuda13.1"}, None]:
            with self.subTest(settings=settings):
                self.resource["change"]["after"]["template"]["gpu_settings"] = settings
                errors, _ = check_patch.compare_gpu_plans(self.before, self.after)
                self.assertTrue(any("driver preset or" in error for error in errors))

    def test_missing_or_invalid_gpu_fields_fail_even_when_both_plans_match(self):
        for field, template in [
            ("template.gpu_settings", {"renamed_settings": {}}),
            ("drivers_preset", {"gpu_settings": {"renamed_preset": "cuda13.0"}}),
            ("drivers_preset", {"gpu_settings": {"drivers_preset": None}}),
            ("drivers_preset", {"gpu_settings": {"drivers_preset": ""}}),
            ("drivers_preset", {"gpu_settings": {"drivers_preset": 13}}),
        ]:
            with self.subTest(template=template):
                self.resource["change"]["after"]["template"] = template
                errors, _ = check_patch.compare_gpu_plans(self.after, self.after)
                self.assertIn(field, " ".join(errors))

    def test_explicitly_disabled_gpu_settings_are_known(self):
        self.resource["change"]["after"]["template"]["gpu_settings"] = None
        self.assertEqual(check_patch.compare_gpu_plans(self.after, self.after), ([], []))

    def test_unrecognized_node_version_fails_even_when_unchanged(self):
        self.resource["change"]["after"]["version"] = "new-format-82"
        errors, _ = check_patch.compare_gpu_plans(self.after, self.after)
        self.assertIn("unsupported MK8s node version", " ".join(errors))

    def test_node_image_change_warns_without_claiming_driver_binary_unchanged(self):
        self.resource["change"]["after"]["version"] = "1.36-nebius-node.83"
        errors, warnings = check_patch.compare_gpu_plans(self.before, self.after)
        self.assertFalse(errors)
        self.assertTrue(any("exact driver binary" in message for message, _ in warnings))

    def test_kubernetes_prefix_change_with_same_node_image_does_not_warn(self):
        self.resource["change"]["after"]["version"] = "1.37-nebius-node.82"
        self.assertEqual(check_patch.compare_gpu_plans(self.before, self.after), ([], []))

    def test_unknown_checked_field_fails_and_unrelated_unknowns_are_ignored(self):
        self.resource["change"]["after_unknown"]["template"]["gpu_settings"] = {"drivers_preset": True}
        errors, _ = check_patch.compare_gpu_plans(self.before, self.after)
        self.assertTrue(any("unknown planned field" in error for error in errors))

    def test_unknown_parent_of_checked_field_fails(self):
        self.resource["change"]["after_unknown"]["template"] = True
        errors, _ = check_patch.compare_gpu_plans(self.before, self.after)
        self.assertTrue(errors)

    def test_missing_gpu_fixture_or_group_fails(self):
        for candidate in [{}, {"gpu_node": {"resource_changes": []}}]:
            with self.subTest(candidate=candidate):
                self.assertTrue(check_patch.compare_gpu_plans(self.before, candidate)[0])

    def test_another_node_group_cannot_stand_in_for_the_target_worker(self):
        self.resource["address"] = "module.k8s.nebius_mk8s_v1_node_group.system[0]"
        errors, _ = check_patch.compare_gpu_plans(self.after, self.after)
        self.assertIn("worker_v2", " ".join(errors))

    def test_missing_planned_node_values_fail(self):
        self.resource["change"]["after"] = None
        self.assertTrue(check_patch.compare_gpu_plans(self.before, self.after)[0])

    def test_reads_real_verbose_plan_shape(self):
        messages = [{"type": "version", "ui": "1.0"}, {"type": "test_plan", "@testrun": "gpu_node", "@testfile": "patch.tftest.hcl", "test_plan": self.before["gpu_node"]}, {"type": "test_summary", "test_summary": {"status": "pass"}}]
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "test.jsonl"
            path.write_text("\n".join(map(json.dumps, messages)))
            self.assertEqual(check_patch.load_plans(path), self.before)
            path.write_text("\n".join(map(json.dumps, messages + [messages[1]])))
            with self.assertRaisesRegex(ValueError, "duplicate"):
                check_patch.load_plans(path)

    def test_rejects_failed_or_empty_test_output(self):
        for content in ["", '{"type":"test_summary","test_summary":{"status":"fail"}}', '{"@level":"error"}', "malformed"]:
            with tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / "test.jsonl"
                path.write_text(content)
                with self.subTest(content=content), self.assertRaises(ValueError):
                    check_patch.load_plans(path)


class HelmPlanTests(unittest.TestCase):
    def setUp(self):
        self.releases = []
        for name in check_patch.HELM_RELEASES:
            values = {
                "name": name, "namespace": "test", "repository": "repo", "version": "1.0.0",
                "chart": "helm-soperator-fluxcd-bootstrap" if name == "soperator_fluxcd_bootstrap" else "raw",
                "force_update": None, "replace": False, "recreate_pods": None,
            }
            self.releases.append({
                "address": f"module.slurm.helm_release.{name}", "name": name, "type": "helm_release",
                "change": {"after": values, "after_unknown": {"metadata": True}},
            })
        self.after = {"helm_values": {"resource_changes": self.releases}}
        self.before = copy.deepcopy(self.after)
        self.change = self.releases[0]["change"]

    def test_allows_bootstrap_version_and_unrelated_chart_value_changes(self):
        self.releases[-1]["change"]["after"]["version"] = "5.1.0"
        self.change["after_unknown"]["values"] = True
        self.change["after"]["set"] = [{"name": "example", "value": "new"}]
        self.assertEqual(check_patch.compare_helm_plans(self.before, self.after), [])

    def test_identity_and_raw_chart_version_changes_fail(self):
        for field in ("name", "namespace", "repository", "chart", "version"):
            with self.subTest(field=field):
                changed = copy.deepcopy(self.before)
                changed["helm_values"]["resource_changes"][0]["change"]["after"][field] = "changed"
                errors = check_patch.compare_helm_plans(self.before, changed)
                self.assertTrue(any(field in error for error in errors))

    def test_only_newly_enabled_destructive_flags_fail(self):
        for flag in ("force_update", "replace", "recreate_pods"):
            with self.subTest(flag=flag):
                self.change["after"][flag] = True
                errors = check_patch.compare_helm_plans(self.before, self.after)
                self.assertTrue(any(f"enabled {flag}" in error for error in errors))
                self.assertEqual(check_patch.compare_helm_plans(self.after, self.after), [])
                self.assertEqual(check_patch.compare_helm_plans(self.after, self.before), [])

    def test_missing_or_duplicate_releases_fail(self):
        with self.assertRaisesRegex(ValueError, "missing helm_values"):
            check_patch.compare_helm_plans(self.before, {})
        duplicate = dict(self.releases[0], address=self.releases[0]["address"] + "[1]")
        self.releases.append(duplicate)
        with self.assertRaisesRegex(ValueError, "duplicate planned Helm release"):
            check_patch.compare_helm_plans(self.before, self.after)
        self.releases.pop()
        removed = self.releases.pop()
        with self.assertRaisesRegex(ValueError, f"missing planned Helm releases: {removed['name']}"):
            check_patch.compare_helm_plans(self.after, self.after)

    def test_missing_and_unknown_checked_fields_fail_even_when_both_plans_match(self):
        for field in (*check_patch.HELM_IDENTITY, "version", *check_patch.HELM_FLAGS):
            with self.subTest(field=field):
                value = self.change["after"].pop(field)
                with self.assertRaisesRegex(ValueError, f"missing planned field {field}"):
                    check_patch.compare_helm_plans(self.after, self.after)
                self.change["after"][field] = value
                self.change["after_unknown"][field] = True
                with self.assertRaisesRegex(ValueError, f"unknown planned field {field}"):
                    check_patch.compare_helm_plans(self.after, self.after)
                del self.change["after_unknown"][field]

    def test_invalid_flag_and_empty_identity_fail(self):
        self.change["after"]["replace"] = "false"
        with self.assertRaisesRegex(ValueError, "replace.*boolean"):
            check_patch.compare_helm_plans(self.before, self.after)
        self.change["after"]["namespace"] = ""
        with self.assertRaisesRegex(ValueError, "namespace.*nonempty"):
            check_patch.compare_helm_plans(self.before, self.after)


class InterfaceTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / "interface.json"
        self.gpu = {
            "platform_driver_presets": variable("map(string)", default={
                "gpu-h100-sxm": "cuda13.0", "gpu-gb300": "cuda13.0", "cpu-d3": None,
            }),
            "use_preinstalled_gpu_drivers": variable("bool", default=True),
        }

    def load(self, variables, *, candidate=False):
        self.path.write_text(json.dumps({"variables": variables}))
        return check_patch.load_interface(self.path, allow_removals=candidate)

    def test_safe_declaration_changes_need_no_review(self):
        before = {
            "size": variable("number", default=1), "region": variable(required=True),
            "value": variable("string"), "lines": variable("list( string )"),
        }
        after = {
            "size": variable("number", default=2), "region": variable(default="eu-north1"),
            "value": variable("any"), "lines": variable("list(string)"), "feature": variable("bool", default=False),
        }
        self.assertEqual(check_patch.compare_interfaces(before, after), [])

    def test_removals_renames_and_required_inputs_need_review(self):
        for before, after, expected in [
            ({"old": variable()}, {}, "old was removed or renamed"),
            ({"old": variable()}, {"new": variable()}, "old was removed or renamed"),
            ({}, {"new": variable(required=True)}, "new is required"),
            ({"size": variable()}, {"size": variable(required=True)}, "size became required"),
        ]:
            with self.subTest(before=before, after=after):
                [(message, _)] = check_patch.compare_interfaces(before, after)
                self.assertIn(expected, message)

    def test_type_changes_need_review_regardless_of_complexity(self):
        for old, new in [
            ("string", "number"), ("string", "object({name=string})"), ("list(string)", "list(any)"),
            ("object({name=string})", "object({name=string,feature=optional(bool,false)})"),
            ("object({name=string})", "object({name=string,feature=bool})"),
        ]:
            with self.subTest(old=old, new=new):
                [(message, _)] = check_patch.compare_interfaces({"value": variable(old)}, {"value": variable(new)})
                self.assertIn("value changed type", message)

    def test_only_changes_to_existing_gpu_defaults_need_review(self):
        after = copy.deepcopy(self.gpu)
        presets = after["platform_driver_presets"]["default"]
        presets["gpu-new"] = "cuda13.1"
        del presets["cpu-d3"]
        self.assertEqual(check_patch.compare_interfaces(self.gpu, after), [])
        presets["gpu-gb300"] = "cuda13.1"
        del presets["gpu-h100-sxm"]
        after["use_preinstalled_gpu_drivers"]["default"] = False
        warnings = check_patch.compare_interfaces(self.gpu, after)
        self.assertEqual(len(warnings), 3)
        for name in ("gpu-gb300", "gpu-h100-sxm", "use_preinstalled_gpu_drivers"):
            self.assertTrue(any(name in message for message, _ in warnings))

    def test_gpu_input_removal_or_loss_of_default_gets_one_review_finding(self):
        for name, declaration in self.gpu.items():
            removed = self.gpu.copy()
            del removed[name]
            required = {**self.gpu, name: variable(declaration["type"], required=True)}
            for after in (removed, required):
                with self.subTest(name=name, after=after):
                    [(message, _)] = check_patch.compare_interfaces(self.gpu, self.load(after, candidate=True))
                    self.assertIn(name, message)

    def test_removing_all_gpu_presets_requires_review_but_missing_baseline_presets_fail(self):
        after = {**self.gpu, "platform_driver_presets": variable("map(string)", default={"cpu-d3": None})}
        warnings = check_patch.compare_interfaces(self.gpu, self.load(after, candidate=True))
        self.assertEqual(len(warnings), 2)
        with self.assertRaisesRegex(ValueError, "platform_driver_presets"):
            self.load(after)

    def test_baseline_and_self_validation_require_both_gpu_inputs(self):
        for name in self.gpu:
            before = self.gpu.copy()
            del before[name]
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, name):
                self.load(before)

    def test_invalid_inventories_fail_on_both_sides(self):
        for candidate in (False, True):
            for reason, variables in [
                ("no input variables", {}),
                ("requiredness", {**self.gpu, "value": {}}),
                ("invalid type", {**self.gpu, "value": variable(123)}),
                ("platform_driver_presets", {**self.gpu, "platform_driver_presets": variable("map(string)")}),
                ("gpu-gb300", {**self.gpu, "platform_driver_presets": variable(default={"gpu-gb300": None})}),
                ("use_preinstalled_gpu_drivers", {**self.gpu, "use_preinstalled_gpu_drivers": variable(default="true")}),
            ]:
                with self.subTest(candidate=candidate, reason=reason), self.assertRaisesRegex(ValueError, reason):
                    self.load(variables, candidate=candidate)

    def test_inspector_errors_fail_even_with_valid_variables(self):
        self.path.write_text(json.dumps({"variables": self.gpu, "diagnostics": [{"severity": "error"}]}))
        with self.assertRaisesRegex(ValueError, "configuration errors"):
            check_patch.load_interface(self.path)


if __name__ == "__main__":
    unittest.main()
