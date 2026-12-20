"""Offline integration fixtures for the Telethon events used by the listener."""
from types import SimpleNamespace
import unittest

from telethon import events, types, utils

import bridge

BELL = "\U0001f514 你有一条新消息"
STAR = "\u2b50 你有一条新消息"


def make_event(chat, author=None, **fields):
    # Let Telethon derive sender_id itself. In particular, an incoming
    # private message often has no from_id, and a supergroup uses PeerChannel.
    msg = types.Message(id=71, peer_id=utils.get_peer(chat), message="not for the webhook",
                        from_id=utils.get_peer(author) if author else None, **fields)
    event = events.NewMessage.Event(msg)
    event._entities = {utils.get_peer_id(person): person for person in (chat, author) if person}
    event._set_client(SimpleNamespace(_self_id=100, _mb_entity_cache={}))
    return event


class ContactEvents(unittest.IsolatedAsyncioTestCase):
    async def test_favorite_selection_matches_id_not_contact_flag_or_name(self):
        for saved in (True, False, None):
            user = types.User(101, first_name="小林", contact=saved, mutual_contact=False)
            self.assertEqual(await bridge.prepare(None, make_event(user), False), BELL)
            self.assertEqual(await bridge.prepare(None, make_event(user), False, {101}), STAR)
        other = types.User(102, first_name="小林", contact=True)
        self.assertEqual(await bridge.prepare(None, make_event(other), False, {101}), BELL)
        self.assertEqual(await bridge.prepare(None, make_event(user, out=True), False, {101}), BELL)

    async def test_group_channel_and_anonymous_authorship(self):
        author = types.User(102, first_name="小林", contact=True)
        group = types.Chat(501, "hidden group", None, 1, None, 1)
        large = types.Channel(502, "hidden supergroup", None, None, megagroup=True)
        broadcast = types.Channel(503, "hidden channel", None, None, broadcast=True)
        other = types.User(103, first_name="Hidden")
        source = types.MessageFwdHeader(date=None, from_id=types.PeerUser(102))
        for event, expected in [
            (make_event(group, author), STAR),
            (make_event(large, author), STAR),
            (make_event(large, large, post_author="hidden admin"), BELL),
            (make_event(broadcast, author, post=True), BELL),
            (make_event(large, other, fwd_from=source), BELL),
            (make_event(group, author, fwd_from=source), STAR),
        ]:
            self.assertEqual(await bridge.prepare(None, event, False), BELL)
            self.assertEqual(await bridge.prepare(None, event, False, {102, 502}), expected)
