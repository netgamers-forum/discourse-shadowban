Discourse shadowban
===================

A [plugin] to make a user's posts invisible to everybody else.

Requires Discourse 2026.7 (ESR) or later. Tested on 2026.7.8 and 2027.1.0-latest.

## Settings

| Setting | Effect |
| --- | --- |
| `shadowban_enabled` | Turns the plugin on or off. |
| `shadowban_users` | The usernames to shadowban. Follows username changes. |
| `shadowban_show_to_staff` | Shows shadowbanned posts to admins and moderators. |

## What is hidden

Posts and topics by a shadowbanned user are hidden from other users in topics (flat and nested view),
topic lists, search, similar topics, user profiles, feeds and digests. They don't send notifications or
mailing list emails, bump topics, or change unread and reply counts.

- Staff can always open a shadowbanned post through a direct link, so that they can moderate it.
- A topic by a shadowbanned user can still be opened through its link if other people replied to it.

## What is not hidden

- Chat messages.
- The user's avatar among a topic's participants.
- Topic addresses in `sitemap.xml`.

[plugin]: https://meta.discourse.org/t/install-a-plugin/19157
