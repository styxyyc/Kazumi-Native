"""Catch an accidental second Core even if both apps still compile."""
import json
from pathlib import Path
import subprocess


def require_common_core(project):
    objects = project["objects"]
    refs = objects[project["rootObject"]]["packageReferences"]
    for index, ref in enumerate(refs):
        if objects[ref]["isa"] == "XCRemoteSwiftPackageReference":
            raise ValueError(f"工程 packageReferences[{index}]（{ref}）不能引用远程 Swift 包")
    local = [ref for ref in refs if objects[ref]["isa"] == "XCLocalSwiftPackageReference"
             and objects[ref]["relativePath"] == "Core"]
    if len(local) != 1:
        raise ValueError("工程必须只引用一个本地 Core 包")
    targets = {target["name"]: target for target in objects.values() if target["isa"] == "PBXNativeTarget"}
    for name in ("Kazumi", "KazumiMac"):
        target = targets[name]
        dependencies = [ref for ref in target["packageProductDependencies"]
                        if objects[ref]["productName"] == "KazumiCore"]
        linked = [objects[file].get("productRef") for phase in target["buildPhases"]
                  if objects[phase]["isa"] == "PBXFrameworksBuildPhase" for file in objects[phase]["files"]]
        if (len(dependencies) != 1 or objects[dependencies[0]]["package"] != local[0]
                or linked.count(dependencies[0]) != 1):
            raise ValueError(f"{name} 必须链接同一份 Core/Package.swift 的 KazumiCore")


if __name__ == "__main__":
    if not Path("Core/Package.swift").is_file():
        raise SystemExit("缺少 Core/Package.swift")
    require_common_core(json.loads(subprocess.check_output([
        "plutil", "-convert", "json", "-o", "-", "Kazumi.xcodeproj/project.pbxproj"
    ])))
    print("Kazumi 和 KazumiMac 均链接同一个本地 KazumiCore。")
