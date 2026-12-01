"""调参闭环：目标方向、达成值、护栏、接入校验。用合成图，不下载、不调 AI。"""
import sys
import unittest
from pathlib import Path
import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from analysis import Analysis
from grade import rgb2lab
from smart import neutral, apply_operations
import tuning


def scene(bright=False):
    """上半天空下半地面的渐变图；bright=True 时大部分贴近高光。"""
    h, w = 400, 600
    y = np.linspace(0, 1, h)[:, None]
    x = np.linspace(0, 1, w)[None, :]
    top = np.dstack([.55 + .1 * x + 0 * y, .62 + 0 * x * y, .78 + 0 * x * y])
    bottom = np.dstack([.42 + .2 * x + .05 * y, .36 + .1 * x + 0 * y, .24 + .1 * y + 0 * x])
    rgb = np.where((y < .5)[..., None], top, bottom)
    if bright:
        rgb = np.clip(rgb + .30, 0, .97)
    rgb = np.clip(rgb, 0, 1)
    image = Image.fromarray((rgb * 255).astype(np.uint8))
    half = np.zeros((h, w), np.float64); half[:h // 2] = 1
    probabilities = np.zeros((150, 128, 128), np.float32)
    labels = {i: 'other%d' % i for i in range(150)}
    labels[2] = 'sky'; labels[13] = 'earth'
    probabilities[2, :64] = 1; probabilities[13, 64:] = 1
    return Analysis(image, probability_result=(probabilities, labels))


def goal(metric, level='moderate', direction='up', region='all'):
    return dict(metric=metric, region=region, direction=direction, level=level)


class TuningTests(unittest.TestCase):
    def setUp(self):
        self.analysis = scene()

    def rendered(self, params):
        return tuning.render_lab(tuning.proxy(self.analysis), params)

    def test_brightness_reaches_each_level_in_the_right_direction(self):
        base = self.rendered(neutral())
        for level, target in zip(tuning.LEVELS, tuning.TARGETS['brightness']):
            for direction, sign in (('up', 1), ('down', -1)):
                params, report = tuning.solve_goal(neutral(), goal('brightness', level, direction), self.analysis)
                self.assertTrue(report['reached'], report)
                moved = np.median(self.rendered(params)[..., 0]) - np.median(base[..., 0])
                self.assertAlmostEqual(moved / (sign * target), 1, delta=.25)

    def test_warmth_on_a_bright_photo_reaches_strong_and_continues_with_tones_after_limit(self):
        bright = scene(bright=True)
        params, report = tuning.solve_goal(neutral(), goal('warmth', 'strong'), bright)
        self.assertGreater(params['temperature'], 1.0)
        self.assertGreater(report['achieved'], 5)
        # 从高位起步拉满放宽后的上限(2.5)仍不够时，继续用高光/阴影染色补足
        high_start = dict(neutral(), temperature=1.5)
        params2, report2 = tuning.solve_goal(high_start, goal('warmth', 'strong'), bright)
        self.assertEqual(params2['temperature'], 2.5)
        self.assertGreater(params2['highlight_chroma'], 0)

    def test_warmth_keeps_the_split_toning_a_style_already_uses(self):
        bright = scene(bright=True)
        styled = dict(neutral(), highlight_chroma=5., highlight_hue=20.)
        params, _ = tuning.solve_goal(styled, goal('warmth', 'strong'), bright)
        self.assertEqual((params['highlight_chroma'], params['highlight_hue']), (5., 20.))

    def test_match_exposure_moves_a_darker_photo_toward_the_reference(self):
        dark = np.asarray(self.analysis.image, np.float32) * .55
        image = Image.fromarray(dark.astype(np.uint8))
        probabilities = np.zeros((150, 128, 128), np.float32)
        probabilities[2, :64] = 1; probabilities[13, 64:] = 1
        labels = {i: 'other%d' % i for i in range(150)}; labels[2] = 'sky'; labels[13] = 'earth'
        target = Analysis(image, probability_result=(probabilities, labels))
        result = tuning.match_exposure(self.analysis, neutral(), target, neutral())
        self.assertGreater(result['exposure'], .1)
        params = dict(neutral(), **result)
        reference = np.median(self.rendered(neutral())[..., 0])
        before = np.median(tuning.render_lab(tuning.proxy(target), neutral())[..., 0])
        after = np.median(tuning.render_lab(tuning.proxy(target), params)[..., 0])
        self.assertLess(abs(after - reference), abs(before - reference))

    def test_match_exposure_leaves_an_identical_photo_alone(self):
        result = tuning.match_exposure(self.analysis, neutral(), self.analysis, neutral())
        self.assertEqual(result, dict(exposure=0., temperature=0., tint=0.))

    def test_warmth_changes_only_the_named_region(self):
        params, report = tuning.solve_goal(neutral(), goal('warmth', 'slight', region='sky'), self.analysis)
        self.assertTrue(report['reached'], report)
        self.assertEqual(params['temperature'], 0)
        self.assertGreater(params['local']['sky']['temperature'], 0)
        base, after = self.rendered(neutral()), self.rendered(params)
        small = tuning.proxy(self.analysis)
        self.assertGreater((after - base)[small.sky > .9][:, 2].mean(), 1.5)
        self.assertLess(np.abs(after - base)[small.land > .99].mean(), .5)

    def test_highlight_guard_stops_and_says_why(self):
        analysis = scene(bright=True)
        params, notes, unmet = tuning.apply_goals(neutral(), [goal('brightness', 'strong', region='sky')], analysis)
        self.assertTrue(unmet)
        self.assertIn('高光', unmet[0])

    def test_mask_across_smooth_area_is_blocked_instead_of_painting_a_patch(self):
        # 遮罩边界落在平滑渐变中间，没有对应的画面边缘：达标也不能调。
        h, w = 400, 600
        rgb = np.dstack([np.linspace(.45, .6, w)[None, :].repeat(h, 0)] * 3)
        probabilities = np.zeros((150, 128, 128), np.float32)
        labels = {i: 'other%d' % i for i in range(150)}
        labels[2] = 'sky'; labels[13] = 'earth'
        probabilities[2, :, :64] = 1; probabilities[13, :, 64:] = 1
        analysis = Analysis(Image.fromarray((rgb * 255).astype(np.uint8)), probability_result=(probabilities, labels))
        params, _, unmet = tuning.apply_goals(neutral(), [goal('brightness', 'strong', region='sky')], analysis)
        self.assertTrue(unmet)
        self.assertIn('色块', unmet[0])

    def test_missing_region_leaves_params_and_reports(self):
        before = neutral()
        params, notes, unmet = tuning.apply_goals(before, [goal('brightness', region='person')], self.analysis)
        self.assertEqual(params, before)
        self.assertFalse(notes)
        self.assertIn('没有识别到', unmet[0])

    def test_unsupported_combination_reports_instead_of_guessing(self):
        before = neutral()
        params, _, unmet = tuning.apply_goals(before, [goal('clarity', region='sky')], self.analysis)
        self.assertEqual(params, before)
        self.assertIn('暂不支持', unmet[0])

    def test_selected_requires_a_selection(self):
        with self.assertRaises(ValueError):
            tuning.apply_goals(neutral(), [goal('brightness', region='selected')], self.analysis)

    def test_selected_region_uses_manual_mask(self):
        selected = ('selection-abc123def456', dict(box=[0, 0, .5, .5]))
        params, _, unmet = tuning.apply_goals(neutral(), [goal('brightness', 'slight', region='selected')], self.analysis, selected)
        self.assertFalse(unmet, unmet)
        self.assertGreater(params['local']['selection-abc123def456']['exposure'], 0)

    def test_invalid_goals_are_rejected(self):
        for bad in ('x', [dict(metric='brightness')], [goal('nope')], [goal('brightness'), goal('brightness')],
                    [goal('brightness', region='x')], [goal('warmth', level='huge')], [goal('warmth', direction='left')]):
            with self.assertRaises(ValueError):
                tuning.parse_goals(bad)
        self.assertEqual(tuning.parse_goals(None), [])

    def test_clarity_falls_back_to_contrast_when_dehaze_does_nothing(self):
        real = tuning.solve_goal
        def no_haze(params, goal, analysis, selected=None):
            if goal['metric'] == 'clarity':
                return params, dict(goal=goal, reached=False, reason='no_effect', parameter=None, before=None, after=None, achieved=0., target=.05)
            return real(params, goal, analysis, selected)
        tuning.solve_goal = no_haze
        try:
            params, notes, _ = tuning.apply_goals(neutral(), [goal('clarity', 'slight')], self.analysis)
        finally:
            tuning.solve_goal = real
        self.assertGreater(params['contrast'], 0)
        self.assertIn('通透', notes[0])

    def test_compare_reports_real_change(self):
        params, _ = apply_operations(neutral(), [dict(parameter='light', mode='set', value=.5)], self.analysis)
        result = tuning.compare(self.analysis, neutral(), self.analysis, params)
        self.assertGreater(result['all']['brightness'], 2)
        self.assertIn('sky', result)


class CliFailureTests(unittest.TestCase):
    def event(self, status):
        return '{"type":"rate_limit_event","rate_limit_info":{"status":"%s","overageDisabledReason":"out_of_credits"}}' % status

    def test_normal_rate_limit_event_is_not_a_failure(self):
        from assistant import early_failure
        for status in ('allowed', 'allowed_warning'):
            self.assertIsNone(early_failure('claude', '{"type":"system"}\n' + self.event(status)))

    def test_rejected_or_plain_quota_text_still_fails(self):
        from assistant import early_failure
        self.assertIsNotNone(early_failure('claude', self.event('rejected')))
        self.assertIsNotNone(early_failure('claude', 'You have hit your usage limit'))


class PlanTests(unittest.TestCase):
    class Engine:
        def __init__(self, analysis):
            self.result = analysis

        def analysis(self, key):
            return self.result, True

    def plan(self, **action):
        return dict(reply='调暖一点', selection='none', variants=[],
                    actions=[dict(id='a', preset='keep', adjustments=[], operations=[], **action)])

    def setUp(self):
        self.engine = self.Engine(scene())
        self.targets = [dict(id='a', params=neutral())]

    def test_plan_without_goals_behaves_as_before(self):
        from assistant import validate_plan
        plan = self.plan()
        plan['actions'][0]['adjustments'] = [dict(parameter='exposure', mode='set', value=.2)]
        result = validate_plan(plan, self.targets, self.engine)
        self.assertEqual(result['changes'][0]['params']['exposure'], .2)
        self.assertEqual(result['reply'], '调暖一点')

    def test_goal_writes_measured_note_and_keeps_other_params(self):
        from assistant import validate_plan
        result = validate_plan(self.plan(goals=[goal('warmth', 'slight')]), self.targets, self.engine)
        change = result['changes'][0]
        self.assertGreater(change['params']['temperature'], 0)
        self.assertEqual(change['params']['exposure'], 0)
        self.assertTrue(any('实测' in note for note in change['notes']))

    def test_unmet_goal_is_appended_to_reply(self):
        from assistant import validate_plan
        result = validate_plan(self.plan(goals=[goal('brightness', region='person')]), self.targets, self.engine)
        self.assertIn('没有识别到', result['reply'])

    def test_selected_goal_without_selection_is_rejected(self):
        from assistant import validate_plan
        with self.assertRaises(ValueError):
            validate_plan(self.plan(goals=[goal('warmth', region='selected')]), self.targets, self.engine)


if __name__ == '__main__':
    unittest.main()
