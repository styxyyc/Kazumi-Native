#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
unset KAZUMI_NETWORK_TESTS KAZUMI_RULES_DIR
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode_27.3.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode_27.3.app/Contents/Developer
fi
manifest_cache=shared
if [[ "${KAZUMI_SEAL:-0}" == 1 && "$1" != release ]]; then
    manifest_cache=none
    python3 Scripts/ECH/prepare.py --archives "${KAZUMI_ECH_ARCHIVES:-Core/.builds}"
fi
xcodebuild -version
xcrun swift --version
xcodebuild -showsdks
xcrun simctl list runtimes
mkdir -p .builds
case "$1" in
    core)
        python3 Scripts/CI/project.py
        echo "仅离线测试。联网目录及未提供的外部规则样本单列为跳过。"
        xcrun swift test --manifest-cache "$manifest_cache" --package-path Core --scratch-path .builds/core --jobs 2 \
            --xunit-output "$PWD/.builds/core.xml"
        python3 Scripts/CI/core_results.py .builds/core-swift-testing.xml
        xcrun swift build --manifest-cache "$manifest_cache" --package-path Core -c release --scratch-path .builds/core --jobs 2
        python3 Scripts/CI/fixture.py
        ;;
    phone|pad)
        python3 Scripts/PrepareAssets.py
        bash Scripts/CI/mobile.sh "$1"
        ;;
    mac)
        python3 Scripts/PrepareAssets.py --mac
        bash Scripts/CheckMac.sh --mac-only
        python3 Scripts/VerifyMacRecovery.py
        if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "${KAZUMI_MAC_XCTEST:-}" == 1 ]]; then
            python3 Scripts/CI/results.py mac "platform=macOS,arch=$(uname -m)" "$PWD/.builds/mac-background"
        elif [[ "${GITHUB_ACTIONS:-}" == true ]]; then
            echo "未在 GitHub 托管环境明确启用 Mac XCTest，宿主未执行。CI 不可计为通过。" >&2
            exit 1
        else
            echo "本地仅运行无窗口验证。Mac XCTest 宿主未执行。"
        fi
        ;;
    release)
        test "${GITHUB_REF_TYPE:-}" = tag || { echo "需要 GitHub 标签事件，演练请使用 release.py --rehearse" >&2; exit 2; }
        python3 Scripts/CI/release.py build --tag "$GITHUB_REF_NAME"
        python3 Scripts/CI/release.py verify --tag "$GITHUB_REF_NAME"
        ;;
    network)
        echo "仅联网抽检。外部接口的状态不影响离线 PR 结果。"
        KAZUMI_NETWORK_TESTS=1 xcrun swift test --package-path Core --scratch-path .builds/network \
            --jobs 2 --xunit-output "$PWD/.builds/network.xml" --filter 'publicCatalog|publicRuleCatalog|publicMacDirectories|onlineCatalogPagesHaveRealContinuations'
        python3 Scripts/CI/core_results.py .builds/network-swift-testing.xml --network
        ;;
    *) echo "未配置的检查目标 $1" >&2; exit 2 ;;
esac
