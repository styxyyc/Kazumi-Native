"""Optional offline fixtures for DolbyPulseTests. Run from the project root before building.

Pass an existing ffmpeg executable with libopenh264. No downloads or app dependencies.
Use a clean isolated worktree. Remove the generated media and test source after testing.
"""
from pathlib import Path
import argparse
import subprocess


def generate(encoder, codec, channels):
    base = Path("KazumiTests") / f"pulse{codec}{channels}"
    # Two 3-second cycles, one burst per channel. The fourth 5.1 channel is LFE.
    tones = []
    for index in range(channels):
        hz = 75 if index == 3 else 600
        start = 0.25 + index * 0.5
        tones.append(f"0.15*sin(2*PI*{hz}*t)*between(mod(t,3),{start},{start + 0.2})")
    layout = "stereo" if channels == 2 else ("5.1" if codec == "aac" else "5.1(side)")
    audio = f"aevalsrc='{'|'.join(tones)}':s=48000:d=6:c={layout}"
    video = "color=black:s=160x96:r=24:d=6,drawbox=color=white:t=fill:enable='between(mod(t,0.5),0.25,0.44)'"
    command = [encoder, "-n", "-loglevel", "error"]
    movie = base.with_suffix(".mp4")
    subprocess.run(command + [
        "-f", "lavfi", "-i", video, "-f", "lavfi", "-i", audio,
        "-c:v", "libopenh264", "-g", "12", "-c:a", codec, "-b:a", "384k", movie
    ], check=True)
    if codec != "aac":
        subprocess.run(command + ["-i", movie, "-c", "copy", base.with_suffix(".mkv")], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("encoder", help="Path to the existing ffmpeg executable")
    args = parser.parse_args()
    source = Path(__file__).with_name("DolbyPulseTests.swift")
    target = Path("KazumiTests") / source.name
    cases = [(codec, count) for codec in ("aac", "ac3", "eac3") for count in (2, 6)]
    media = [
        target.parent / f"pulse{codec}{count}.{ext}"
        for codec, count in cases
        for ext in (("mp4",) if codec == "aac" else ("mp4", "mkv"))
    ]
    for path in [target, *media]:
        if path.exists() or path.is_symlink():
            parser.error(f"拒绝覆盖已有文件 {path}")
    template = source.read_bytes()
    for audio_codec, channel_count in cases:
        generate(args.encoder, audio_codec, channel_count)
    for path in media:
        if not path.is_file() or not path.stat().st_size:
            parser.error(f"测试片生成失败 {path}")
    with target.open("xb") as output:
        output.write(template)
