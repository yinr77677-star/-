"""Cross-platform regression tests for the Windows anonymous-pipe reader."""
import asyncio
import os
import unittest
from unittest.mock import patch

import bridge


class DesktopPipeTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        reader, self.writer = os.pipe()
        self.addCleanup(os.close, reader)
        self.reader = bridge.WindowsPipe(reader)

    async def test_multiple_frames_crlf_and_eof(self):
        os.write(self.writer, b'{"cmd":"login"}\r\n{"cmd":"stop"}\n')
        os.close(self.writer)
        self.assertEqual(await bridge.read_command(self.reader), {"cmd": "login"})
        self.assertEqual(await bridge.read_command(self.reader), {"cmd": "stop"})
        self.assertEqual(await self.reader.readline(), b"")

    async def test_oversized_frame_rejected(self):
        os.close(self.writer)
        with patch.object(bridge.os, "read", side_effect=[b"x"*4096]*17):
            with self.assertRaises(bridge.Problem):
                await self.reader.readline()

    async def test_shutdown_without_waiting_for_parent_eof(self):
        os.write(self.writer, b'{"cmd":"invalid"}\n')
        try:
            with self.assertRaises(bridge.Problem):
                await asyncio.wait_for(bridge.serve(self.reader), 2)
        finally:
            os.close(self.writer)
