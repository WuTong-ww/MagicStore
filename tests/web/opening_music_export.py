import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))

import web_opening_music
import web_pack_music


class OpeningMusicPackaging(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='magicstore-opening-test-')
        self.addCleanup(self.temp.cleanup)
        self.area = Path(self.temp.name)
        self.stage = self.area / 'project'
        self.output = self.area / 'output'
        self.output.mkdir()
        self.paths = web_pack_music.music_sources(False, True)

    def build(self, paths, user_dir='MagicStorePreviewR3'):
        return web_opening_music.build_opening_music(ROOT, self.stage, self.output, paths, user_dir)

    def test_no_music_has_no_payload_or_encoder_dependency(self):
        self.assertIsNone(self.build(set()))
        self.assertEqual(list(self.output.iterdir()), [])

    def test_missing_selected_source_fails_before_publication(self):
        with self.assertRaisesRegex(ValueError, 'opening music source'):
            self.build(self.paths)
        self.assertEqual(list(self.output.iterdir()), [])

    def test_settings_path_uses_the_variant_user_directory(self):
        self.assertEqual(web_opening_music.settings_file(ROOT, 'MagicStoreModelScopeAI'),
                         '/userfs/MagicStoreModelScopeAI/presentation.cfg')
        with self.assertRaises(ValueError):
            web_opening_music.settings_file(ROOT, '../invalid')

    def test_build_config_validates_required_types_and_ranges(self):
        config = web_opening_music.load_config(ROOT)
        self.assertEqual(config['bitrate_kbps'], 96)
        self.assertEqual(config['fade_in_seconds'], 1.0)
        for override in ({'version': True}, {'bitrate_kbps': 95},
                         {'fade_in_seconds': -1}, {'timeout_seconds': float('nan')}, {'extra': 0}):
            with self.subTest(override=override):
                with self.assertRaises(ValueError):
                    web_opening_music.validate_config(config | override)

    def test_fixture_uses_the_title_track_and_external_seekable_mp3(self):
        self.assertIsNotNone(shutil.which('ffmpeg'), 'ffmpeg is required for the opening music packaging test')
        web_pack_music.prepare_music(self.stage, self.area, self.paths, True)
        meta = self.build(self.paths)
        payload = (self.output / meta['file']).read_bytes()
        self.assertEqual(meta['bytes'], len(payload))
        self.assertEqual(meta['sha256'], hashlib.sha256(payload).hexdigest())
        self.assertEqual(meta['file'], f"opening-music-{meta['sha256']}.bin")
        catalog = json.loads((ROOT / 'data/audio.json').read_text(encoding='utf8'))
        audio = json.loads((ROOT / 'data/ui/audio.json').read_text(encoding='utf8'))
        title_slot = catalog['routing']['page_slots']['title']
        self.assertEqual(meta['track_id'], catalog['slots'][title_slot]['track_id'])
        self.assertEqual(meta['crossfade_seconds'], catalog['crossfade_seconds'])
        self.assertEqual(meta['volume'], audio['defaults']['music'])
        self.assertEqual(meta['settings_file'], '/userfs/MagicStorePreviewR3/presentation.cfg')
        self.assertEqual(set(path.name for path in self.output.iterdir()), {meta['file']})
        self.assertEqual(payload[:4], b'MSB1')
        self.assertNotIn(b'LAME', payload)
        clear_mp3 = bytes(value ^ 0xA5 for value in payload[4:])
        self.assertIn(b'Info', clear_mp3[:1024])
        result = subprocess.run(['ffmpeg', '-hide_banner', '-loglevel', 'error', '-xerror', '-f', 'mp3',
                                 '-i', 'pipe:0', '-f', 'null', '-'], input=clear_mp3, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr.decode(errors='replace'))
        web_opening_music.verify_opening_music(self.output, meta)
        target = self.output / meta['file']
        target.write_bytes(payload[:-1])
        with self.assertRaises(ValueError):
            web_opening_music.verify_opening_music(self.output, meta)


if __name__ == '__main__':
    unittest.main()
