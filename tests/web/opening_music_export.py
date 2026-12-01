import hashlib
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))

import web_audio
import web_opening_music
import web_pack_music


class OpeningMusicPackaging(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        fixture = tempfile.TemporaryDirectory(prefix='magicstore-opening-test-')
        cls.addClassCleanup(fixture.cleanup)
        cls.area = Path(fixture.name)
        cls.stage = cls.area / 'project'
        cls.paths = web_pack_music.music_sources(False, True)
        cls.catalog = json.loads((ROOT / 'data/audio.json').read_text(encoding='utf8'))
        cls.track_ids = {slot['track_id'] for slot in cls.catalog['slots'].values()}
        web_pack_music.prepare_music(cls.stage, cls.area, cls.paths, True)

    def setUp(self):
        output = tempfile.TemporaryDirectory(prefix='output-', dir=self.area)
        self.addCleanup(output.cleanup)
        self.output = Path(output.name)

    def build(self, paths, user_dir='MagicStorePreviewR3', stage=None):
        return web_opening_music.build_opening_music(ROOT, stage or self.stage, self.output, paths, user_dir)

    def test_no_music_has_no_payload_or_encoder_dependency(self):
        with patch.object(web_opening_music, 'ffmpeg', side_effect=AssertionError('unexpected encoder')):
            self.assertIsNone(self.build(set()))
            web_opening_music.verify_opening_music(self.output, None)
        self.assertEqual(list(self.output.iterdir()), [])

    def test_missing_any_selected_source_fails_before_publication(self):
        opening_path = 'assets/audio/music/gentle_breeze.ogg'
        self.assertIn(opening_path, self.paths)
        with self.assertRaisesRegex(ValueError, 'music source'):
            self.build({opening_path})
        with self.assertRaisesRegex(ValueError, 'music source'):
            self.build(self.paths, stage=self.area / 'missing-staged-project')
        self.assertEqual(list(self.output.iterdir()), [])

    def test_settings_path_uses_the_variant_user_directory(self):
        for user_dir in ['MagicStoreModelScopeAI', 'ZeroHourStore', 'MagicStorePreviewR3']:
            with self.subTest(user_dir=user_dir):
                self.assertEqual(web_opening_music.settings_file(ROOT, user_dir),
                                 f'/userfs/{user_dir}/presentation.cfg')
        with self.assertRaises(ValueError):
            web_opening_music.settings_file(ROOT, '../invalid')

    def test_build_configs_validate_required_types_and_ranges(self):
        config = web_opening_music.load_config(ROOT)
        self.assertEqual(config['bitrate_kbps'], 96)
        self.assertEqual(config['fade_in_seconds'], 1.0)
        for override in ({'version': True}, {'bitrate_kbps': 95}, {'fade_in_seconds': -1},
                         {'timeout_seconds': float('nan')}, {'extra': 0}):
            with self.subTest(override=override), self.assertRaises(ValueError):
                web_opening_music.validate_config(config | override)

    def test_fixture_config_rejects_missing_duplicate_and_malformed_frequencies(self):
        frequencies = {'gentle_breeze': 220, 'sheep': 331, 'evening_harmony': 443, 'fabric_of_life': 557}
        fixture = web_pack_music.load_fixture_config()
        self.assertEqual(fixture['duration_seconds'], 36)
        self.assertEqual(fixture['track_frequencies_hz'], frequencies)
        variants = [{'duration_seconds': 4}, {'volume': True}, {'channels': 3},
                    {'track_frequencies_hz': {}}, {'track_frequencies_hz': frequencies | {'sheep': 220}},
                    {'track_frequencies_hz': frequencies | {'../sheep': 331}}]
        for override in variants:
            with self.subTest(override=override), self.assertRaises(ValueError):
                web_pack_music.validate_fixture_config(fixture | override)

    def test_fixture_exports_each_authorized_track_once_and_verifies_all_binaries(self):
        metadata = self.build(self.paths)
        audio = json.loads((ROOT / 'data/ui/audio.json').read_text(encoding='utf8'))
        title_slot = self.catalog['routing']['page_slots']['title']
        self.assertEqual(metadata['track_id'], self.catalog['slots'][title_slot]['track_id'])
        self.assertEqual(metadata['crossfade_seconds'], self.catalog['crossfade_seconds'])
        self.assertEqual(metadata['volume'], audio['defaults']['music'])
        self.assertEqual(metadata['settings_file'], '/userfs/MagicStorePreviewR3/presentation.cfg')
        authorized = {entry['id'] for entry in web_audio.load()['tracks']}
        self.assertEqual(authorized, {'gentle_breeze', 'sheep', 'evening_harmony', 'fabric_of_life'})
        self.assertEqual(set(metadata['tracks']), authorized)
        self.assertEqual(len(metadata['tracks']), len(self.track_ids))
        self.assertEqual(self.catalog['slots']['day']['track_id'], self.catalog['slots']['deduction']['track_id'])
        expected_files = {entry['file'] for entry in metadata['tracks'].values()}
        self.assertEqual(len(expected_files), len(authorized))
        self.assertEqual(set(path.name for path in self.output.iterdir()), expected_files)
        for track, entry in metadata['tracks'].items():
            with self.subTest(track=track):
                payload = (self.output / entry['file']).read_bytes()
                self.assertEqual(set(entry), {'file', 'sha256', 'bytes'})
                self.assertEqual(entry['bytes'], len(payload))
                self.assertEqual(entry['sha256'], hashlib.sha256(payload).hexdigest())
                self.assertEqual(entry['file'], f"opening-music-{entry['sha256']}.bin")
                self.assertEqual(payload[:4], b'MSB1')
                clear_mp3 = bytes(value ^ 0xA5 for value in payload[4:])
                self.assertIn(b'Info', clear_mp3[:1024])
        web_opening_music.verify_opening_music(self.output, metadata)

        # Losing or corrupting a secondary track is a packaging error even when the title is intact.
        secondary = self.output / metadata['tracks']['evening_harmony']['file']
        payload = secondary.read_bytes()
        secondary.write_bytes(payload[:-1])
        with self.assertRaises(ValueError):
            web_opening_music.verify_opening_music(self.output, metadata)
        secondary.unlink()
        with self.assertRaises(ValueError):
            web_opening_music.verify_opening_music(self.output, metadata)


if __name__ == '__main__':
    if shutil.which('ffmpeg') is None:
        raise SystemExit('ffmpeg is required for the opening music packaging tests')
    unittest.main()
