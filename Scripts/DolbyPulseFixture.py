"""Optional offline fixtures for DolbyPulseTests. Run from the project root before building.

Pass an existing ffmpeg executable with libopenh264. No downloads or app dependencies.
Only generated test files belong in the test target. Use a clean isolated worktree.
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
    for audio_codec in ("aac", "ac3", "eac3"):
        for channel_count in (2, 6):
            generate(args.encoder, audio_codec, channel_count)
