Discourse shadowban
===================

A [plugin] to make a user's posts invisible to everybody else, for a limited time.

Requires Discourse 2026.7 (ESR) or later. Tested on 2026.7.8 and 2027.1.0-latest.

## How it works

Every post and topic a user writes during a shadowban is marked. Marked posts and topics are only visible
to their author, and stay hidden after the shadowban ends. Anything written before or after is not affected.

They are left out of topics (flat and nested view), topic lists, search, similar topics, user profiles,
feeds and digests. They don't send notifications or mailing list emails, bump topics, or change unread and
reply counts.

Staff can always open a marked post through a direct link, so that they can moderate it.

## Settings

| Setting | Effect |
| --- | --- |
| `shadowban_enabled` | Turns the plugin on or off. While off, everything is visible and nothing is marked. |
| `shadowban_show_to_staff` | Shows marked posts to admins and moderators. |

## What is not hidden

- Chat messages, likes and reactions.
- The user's avatar among a topic's participants.
- Topic addresses in `sitemap.xml`.

[plugin]: https://meta.discourse.org/t/install-a-plugin/19157
