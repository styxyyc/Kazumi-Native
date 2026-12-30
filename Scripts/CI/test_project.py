import unittest

from project import require_common_core


def fixture():
    return {
        "rootObject": "root",
        "objects": {
            "root": {"isa": "PBXProject", "packageReferences": ["local", "other"]},
            "local": {"isa": "XCLocalSwiftPackageReference", "relativePath": "Core"},
            "other": {"isa": "XCLocalSwiftPackageReference", "relativePath": "Other"},
            "phone": {"isa": "PBXNativeTarget", "name": "Kazumi", "buildPhases": ["f1"],
                      "packageProductDependencies": ["p1"]},
            "mac": {"isa": "PBXNativeTarget", "name": "KazumiMac", "buildPhases": ["f2"],
                    "packageProductDependencies": ["p2"]},
            "p1": {"isa": "XCSwiftPackageProductDependency", "productName": "KazumiCore", "package": "local"},
            "p2": {"isa": "XCSwiftPackageProductDependency", "productName": "KazumiCore", "package": "local"},
            "f1": {"isa": "PBXFrameworksBuildPhase", "files": ["b1"]},
            "f2": {"isa": "PBXFrameworksBuildPhase", "files": ["b2"]},
            "b1": {"isa": "PBXBuildFile", "productRef": "p1"},
            "b2": {"isa": "PBXBuildFile", "productRef": "p2"},
        },
    }


class ProjectTests(unittest.TestCase):
    def test_requires_shared_reference_and_actual_linkage(self):
        require_common_core(fixture())
        for obj, key, value in (("p2", "package", "other"), ("p1", "productName", "Copy"),
                                ("f2", "files", []), ("other", "relativePath", "Core")):
            project = fixture()
            project["objects"][obj][key] = value
            with self.subTest(obj=obj, key=key), self.assertRaises(ValueError):
                require_common_core(project)

    def test_rejects_remote_package_reference(self):
        project = fixture()
        project["objects"]["root"]["packageReferences"].append("remote")
        project["objects"]["remote"] = {
            "isa": "XCRemoteSwiftPackageReference",
            "repositoryURL": "https://example.invalid/Package.git",
        }
        with self.assertRaisesRegex(ValueError, r"packageReferences\[2\].*remote"):
            require_common_core(project)

    def test_allows_other_local_package_reference(self):
        project = fixture()
        project["objects"]["root"]["packageReferences"].append("extra")
        project["objects"]["extra"] = {
            "isa": "XCLocalSwiftPackageReference",
            "relativePath": "AnotherLocalPackage",
        }
        require_common_core(project)
