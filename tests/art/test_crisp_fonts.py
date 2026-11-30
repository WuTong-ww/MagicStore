"""The live body faces use MSDF without changing their source font files."""
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]


class CrispBodyFonts(unittest.TestCase):
    def test_body_imports(self):
        policy = json.loads((ROOT / 'data/ui/font_policy.json').read_text(encoding='utf8'))
        for role in ('regular', 'ascii_mono'):
            with self.subTest(role=role):
                font = ROOT / policy[role].removeprefix('res://')
                params = font.with_suffix(font.suffix+'.import').read_text(encoding='utf8').split('[params]',1)[1]
                for key, expected in {
                    'multichannel_signed_distance_field': 'true',
                    'msdf_pixel_range': '8',
                    'msdf_size': '48',
                    'generate_mipmaps': 'false',
                }.items():
                    match = re.search(r'^'+key+r'=(.+)$', params, re.M)
                    self.assertIsNotNone(match, key)
                    self.assertEqual(match.group(1).strip(), expected, role+': '+key)


if __name__ == '__main__':
    unittest.main()
