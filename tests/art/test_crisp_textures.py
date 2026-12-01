"""Every importable decorative image retains mip levels for scaled drawing."""
import configparser
import os
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]


class CrispTextureImports(unittest.TestCase):
    def test_importable_images_generate_mipmaps(self):
        checked = 0
        missing = []
        for folder, directories, files in os.walk(ROOT / 'assets'):
            if '.gdignore' in files:
                directories.clear()
                continue
            for name in files:
                if not name.endswith('.import'):
                    continue
                path = Path(folder) / name
                descriptor = path.read_text(encoding='utf8')
                if 'importer="texture"' not in descriptor:
                    continue
                config = configparser.ConfigParser(interpolation=None, allow_no_value=True, delimiters=('=',))
                config.read_string(descriptor, source=str(path))
                if config.get('remap', 'importer', fallback='') != '"texture"':
                    continue
                checked += 1
                if not config.getboolean('params', 'mipmaps/generate', fallback=False):
                    missing.append(str(path.relative_to(ROOT)))
        self.assertGreater(checked, 0, 'no live image imports were checked')
        self.assertEqual(len(missing), 0, f'{len(missing)}/{checked} image imports lack mipmaps: {missing[:8]}')


if __name__ == '__main__':
    unittest.main()
