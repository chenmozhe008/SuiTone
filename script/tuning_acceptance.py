"""调参闭环验收：公开样片上跑三档目标，打印目标与实测，出对比拼图给人看。不调 AI、不发照片。

用法：~/.cache/photo-edit/venv/bin/python -I script/tuning_acceptance.py [输出目录]
"""
from datetime import datetime
from pathlib import Path
from time import perf_counter
import sys
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'engine'))
from analysis import Analysis
from grade import grade
from smart import neutral
import tuning

SAMPLES = ROOT / 'output/expanded-public-samples-20261029'
HAZE = ROOT / 'output/scene-matched-samples-20261029/Haze in Mountains.jpg'
CASES = [(SAMPLES / 'Portrait-of-a-woman.jpg', [('brightness', 'all', 'up'), ('brightness', 'person', 'up'), ('warmth', 'all', 'up'), ('saturation', 'all', 'down')]),
         (SAMPLES / 'Street photographer on Nanjing Road at night.jpg', [('brightness', 'person', 'up'), ('warmth', 'all', 'down'), ('contrast', 'all', 'up')]),
         (SAMPLES / 'A vegetarian plate of food.jpg', [('brightness', 'all', 'up'), ('saturation', 'all', 'up')]),
         (SAMPLES / 'Interior of old Cafe.JPG', [('warmth', 'all', 'up'), ('contrast', 'all', 'up')]),
         (ROOT / 'output/backlit-candidates-20261029/Sidney Ken Backlit Sunset.jpg', [('warmth', 'sky', 'up'), ('brightness', 'person', 'up')]),
         (HAZE, [('clarity', 'all', 'up'), ('brightness', 'sky', 'down'), ('warmth', 'sky', 'up')])]
WIDTH = 300
LABEL = 54


def font():
    for path in ('/System/Library/Fonts/STHeiti Medium.ttc', '/System/Library/Fonts/PingFang.ttc'):
        if Path(path).exists():
            return ImageFont.truetype(path, 15)
    return ImageFont.load_default()


def main():
    folder = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / 'output' / ('tuning-acceptance-' + datetime.now().strftime('%Y%m%d-%H%M%S'))
    folder.mkdir(parents=True)
    typeface = font()
    rows = []
    slowest = 0.
    for path, goals in CASES:
        image = Image.open(path).convert('RGB')
        image.thumbnail((1200, 1200))
        analysis = Analysis(image)
        height = round(image.height * WIDTH / image.width)
        for metric, region, direction in goals:
            tiles = [('原图', image, '')]
            for level in tuning.LEVELS:
                start = perf_counter()
                goal = dict(metric=metric, region=region, direction=direction, level=level)
                params, report = tuning.solve_goal(neutral(), goal, analysis)
                slowest = max(slowest, perf_counter() - start)
                mark = '达成' if report['reached'] else report['reason']
                amount = tuning._amount(metric, report['achieved'])
                print(f'{path.name[:24]:24s} {region:7s}{metric:11s}{direction:5s}{level:9s} 目标 {tuning._amount(metric, report["target"]):>6s} 实测 {amount:>6s} {mark}')
                tiles.append((f'{level} 实测 {amount} {mark}', grade(image, analysis=analysis, **params), ''))
            sheet = Image.new('RGB', (WIDTH * 4 + 15, height + LABEL), (24, 24, 24))
            draw = ImageDraw.Draw(sheet)
            title = f'{path.stem[:22]}｜{tuning.REGION_TITLES[region]}{tuning.METRIC_TITLES[metric]} {"↑" if direction == "up" else "↓"}'
            draw.text((6, 4), title, font=typeface, fill=(255, 255, 255))
            for index, (label, picture, _) in enumerate(tiles):
                x = index * (WIDTH + 5)
                sheet.paste(picture.resize((WIDTH, height), Image.Resampling.LANCZOS), (x, LABEL))
                draw.text((x + 6, 28), label, font=typeface, fill=(235, 190, 120))
            rows.append(sheet)
    total = sum(row.height + 10 for row in rows)
    board = Image.new('RGB', (rows[0].width, total), (24, 24, 24))
    y = 0
    for row in rows:
        board.paste(row, (0, y))
        y += row.height + 10
    output = folder / 'levels.jpg'
    board.save(output, quality=88)
    print('最慢一次求解 %.2f 秒' % slowest)
    print('拼图', output)


if __name__ == '__main__':
    main()
