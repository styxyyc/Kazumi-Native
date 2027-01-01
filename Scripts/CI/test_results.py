import unittest
import xml.etree.ElementTree as ET

from core_results import summarize
from results import validate


class ResultTests(unittest.TestCase):
    def test_empty_or_skipped_only_cannot_pass(self):
        for cases in ("", '<testcase name="activeRuleSamples()"><skipped/></testcase>',
                      '<testcase/><testcase name="regression()"><skipped/></testcase>',
                      '<testcase><failure/></testcase>'):
            with self.assertRaises(ValueError):
                summarize(ET.fromstring(f"<testsuite>{cases}</testsuite>"))

    def test_known_opt_in_test_is_not_counted_as_passed(self):
        result = summarize(ET.fromstring(
            '<testsuite><testcase/><testcase name="publicCatalog()"><skipped/></testcase></testsuite>'))
        self.assertIn("通过 1 项，跳过 1 项", result)

    def test_seal_requires_ech_boundary_test(self):
        report = ET.fromstring('<testsuite><testcase name="ordinary()"/></testsuite>')
        with self.assertRaisesRegex(ValueError, "封版未实际执行 ECH 边界测试"):
            summarize(report, seal=True)

    def test_platform_requires_actual_passing_tests(self):
        for total, passed, skipped in ((0, 0, 0), (2, 1, 1), (2, 1, 0)):
            with self.assertRaises(ValueError):
                validate(dict(totalTestCount=total, passedTests=passed, skippedTests=skipped, result="Passed"))

    def test_renamed_or_deselected_case_cannot_hide_among_green_tests(self):
        from results import validate_selection

        case = {"nodeType": "Test Case", "result": "Passed",
                "nodeIdentifierURL": "test://com.apple.xcode/Kazumi/KazumiTests/StorageTests/testRead"}
        report = {"testNodes": [{"nodeType": "Test Suite", "children": [case]}]}
        suite = "KazumiTests/StorageTests"
        self.assertEqual(validate_selection(report, [suite, suite + "/testRead"]), [suite + "/testRead"])
        for name in (suite + "/testMissing", "KazumiMacTests/StorageTests", "KazumiTests/Storage"):
            with self.assertRaises(ValueError):
                validate_selection(report, [suite, name])
        case["result"] = "Skipped"
        with self.assertRaises(ValueError):
            validate_selection(report, [suite])

    def test_network_selection_requires_each_public_check(self):
        from core_results import PUBLIC

        data = "".join(f'<testcase name="{name}"/>' for name in PUBLIC)
        root = ET.fromstring(f"<testsuite>{data}</testsuite>")
        self.assertIn("4 项", summarize(root, network=True))
        root.remove(root[0])
        with self.assertRaises(ValueError):
            summarize(root, network=True)
