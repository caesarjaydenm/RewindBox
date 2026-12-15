#!/usr/bin/env python3
"""Runs the SQL of RewindBox Ultimate on a real SQLite, without Flutter.

The statements are read from the Dart sources, so this checks what ships.
"""
import pathlib
import re
import sqlite3
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
ULTIMATE = ROOT / 'lib/ultimate'


def dart(path):
    return (ULTIMATE / path).read_text(encoding='utf-8')


def schema():
    body = dart('data/ultimate_database.dart').split('List<String> schema = [', 1)[1]
    body = body.split('\n  ];', 1)[0]
    found = []
    for long, short in re.findall(r"'''(.*?)'''|((?:'[^'\n]*'\s*)+)", body, re.S):
        found.append(long or ''.join(re.findall(r"'([^'\n]*)'", short)))
    return found


def block(path, start):
    """The ''' statement of [path] that begins with [start]."""
    return next(text for text in re.findall(r"'''(.*?)'''", dart(path), re.S)
                if text.strip().startswith(start))


def original(name):
    source = (ROOT / 'lib/data/datasources/sqlite_service.dart').read_text(encoding='utf-8')
    return next(text for text in re.findall(r"'''(.*?)'''", source, re.S)
                if text.strip().startswith(f'CREATE TABLE IF NOT EXISTS {name} ('))


class UltimateSql(unittest.TestCase):
    def setUp(self):
        self.own = sqlite3.connect(':memory:', isolation_level=None)
        self.own.execute('PRAGMA foreign_keys = ON')
        for statement in schema() * 2:  # running it again must be harmless
            self.own.execute(statement)

    def library(self):
        db = sqlite3.connect(':memory:', isolation_level=None)
        for table in ('app_systems', 'user_roms', 'user_screenscraper_metadata'):
            db.execute(original(table))
        db.execute("INSERT INTO app_systems (id, real_name, folder_name) VALUES ('ios', 'iOS', 'ios')")
        return db

    def test_every_table_exists(self):
        names = {row[0] for row in self.own.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        self.assertLessEqual({'external_games', 'play_sessions', 'collections', 'collection_games',
                              'backlog', 'boot_animations', 'ultimate_settings'}, names)

    def test_original_schema_version_is_untouched(self):
        # A higher version would make the original app drop the library.
        source = (ROOT / 'lib/data/datasources/sqlite_service.dart').read_text(encoding='utf-8')
        self.assertIn('_databaseVersion = 112;', source)

    def test_nothing_is_dropped(self):
        for path in ULTIMATE.rglob('*.dart'):
            self.assertNotRegex(path.read_text(encoding='utf-8'), r'DROP TABLE|DROP COLUMN')

    def save(self, title, playtime=0):
        self.own.execute(block('data/external_games_repository.dart', 'INSERT INTO external_games'), [
            'g1', 'ios', 'NFS g1.iosapp', title, '', '2005', '', 'Xbox 360', 'com.bep1s.nfsmwios',
            'shortcut', '', 'NFSMW', '', '', '', '', 0, playtime, None, None, 'now', 'now'])

    def test_saving_again_edits_without_resetting_playtime(self):
        self.save('First', 120)
        self.save('Second', 0)
        rows = self.own.execute('SELECT title, play_time FROM external_games').fetchall()
        self.assertEqual(rows, [('Second', 120)])

    def test_mirror_keeps_favorite_and_playtime_of_the_row(self):
        db = self.library()
        statement = block('data/external_games_repository.dart', 'INSERT INTO user_roms')
        path = 'rewindbox-ext://ios/g1'
        db.execute(statement, ['ios', 'NFS.iosapp', path, 'Old', '', '', '', 0, 0, None])
        db.execute('UPDATE user_roms SET is_favorite = 1, play_time = 900')
        db.execute(statement, ['ios', 'NFS.iosapp', path, 'New', '', '', '', 0, 0, None])
        self.assertEqual(db.execute('SELECT title_name, is_favorite, play_time FROM user_roms').fetchall(),
                         [('New', 1, 900)])

    def test_restore_keeps_the_higher_values(self):
        db = self.library()
        db.execute("INSERT INTO user_roms (app_system_id, filename, rom_path, play_time, last_played) "
                   "VALUES ('ios', 'a', 'p', 500, '2026-12-01T00:00:00')")
        statement = block('services/backup_service.dart', 'UPDATE user_roms SET')
        db.execute(statement, [1, 100, '2026-01-01T00:00:00', 'a', 'ios'])
        self.assertEqual(db.execute('SELECT is_favorite, play_time, last_played FROM user_roms').fetchone(),
                         (1, 500, '2026-12-01T00:00:00'))
        db.execute('UPDATE user_roms SET last_played = NULL')
        db.execute(statement, [0, 800, '', 'a', 'ios'])
        self.assertEqual(db.execute('SELECT is_favorite, play_time, last_played FROM user_roms').fetchone(),
                         (1, 800, None))

    def test_deleting_a_collection_keeps_the_games(self):
        self.save('Game')
        self.own.execute("INSERT INTO collections (id, name, created_at) VALUES ('c', 'Racing', 'now')")
        self.own.execute("INSERT INTO collection_games VALUES ('c', 'ios', 'NFS g1.iosapp', 'Game', 0, 'now')")
        self.own.execute("DELETE FROM collections WHERE id = 'c'")
        self.assertEqual(self.own.execute('SELECT COUNT(*) FROM collection_games').fetchone(), (0,))
        self.assertEqual(self.own.execute('SELECT COUNT(*) FROM external_games').fetchone(), (1,))

    def test_every_static_statement_compiles(self):
        """Prepares each literal statement against the two schemas."""
        self.own.execute("ATTACH ':memory:' AS library")
        for table in ('app_os', 'app_systems', 'app_emulators', 'user_roms',
                      'user_screenscraper_metadata', 'user_screenscraper_credentials'):
            self.own.execute(original(table).replace('EXISTS ', 'EXISTS library.', 1))
        checked = 0
        for path in ULTIMATE.rglob('*.dart'):
            if path.name == 'ultimate_database.dart':
                continue
            source = re.sub(r'//[^\n]*', '', path.read_text(encoding='utf-8'))
            texts = re.findall(r"'''(.*?)'''", source, re.S)
            source = re.sub(r"'''.*?'''", '', source, flags=re.S)
            for group in re.findall(r"""((?:(?:'[^'\n]*'|"[^"\n]*")\s*)+)""", source):
                texts.append(''.join(part[1:-1] for part in re.findall(r"""'[^'\n]*'|"[^"\n]*\"""", group)))
            for text in texts:
                text = text.strip()
                if not re.match(r'(SELECT|INSERT|UPDATE|DELETE) .*(FROM|INTO|SET) ', text, re.S) or '$' in text:
                    continue
                with self.subTest(file=path.name, sql=text[:60]):
                    self.own.execute('EXPLAIN ' + text, [None] * text.count('?'))
                checked += 1
        self.assertGreater(checked, 25)


if __name__ == '__main__':
    unittest.main()
