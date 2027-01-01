"""Swift Testing counts skips in its console total. Report separate counts in CI."""
from pathlib import Path
import os
import sys
import xml.etree.ElementTree as ET


PUBLIC = {"publicCatalog()", "publicRuleCatalog()", "onlineCatalogPagesHaveRealContinuations()", "publicMacDirectories()"}


def summarize(root, network=False, *, seal=False):
    cases = root.findall(".//testcase")
    skipped = [case.get("name") for case in cases if case.find("skipped") is not None]
    if root.findall(".//failure") or root.findall(".//error") or len(cases) == len(skipped):
        raise ValueError("没有成功执行核心测试，或测试中存在失败")
    if network:
        if skipped or {case.get("name") for case in cases} != PUBLIC:
            raise ValueError("公开服务抽检未完整运行")
        return f"公开服务抽检通过 {len(cases)} 项，0 跳过。"
    if seal and not any(
            case.get("name") == "echRespectsOriginProxyAndPrivacyBoundaries()" and case.find("skipped") is None
            for case in cases):
        raise ValueError("封版未实际执行 ECH 边界测试")
    unexpected = set(skipped) - PUBLIC - {"upstreamCorpus()", "activeRuleSamples()"}
    if unexpected:
        raise ValueError(f"有预期外的跳过项：{sorted(unexpected)}")
    return f"Swift 离线测试通过 {len(cases) - len(skipped)} 项，跳过 {len(skipped)} 项。{'、'.join(sorted(skipped))}"


if __name__ == "__main__":
    message = summarize(ET.parse(sys.argv[1]), "--network" in sys.argv, seal=os.getenv("KAZUMI_SEAL") == "1")
    print(message)
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a", encoding="utf-8") as file:
            print(message, file=file)
