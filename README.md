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

Direct links still work, so that a link shared by the shadowbanned user does not give the shadowban away:

- A marked topic opens normally, with all of its author's posts.
- A link to a marked reply shows that reply in its topic, but no other marked replies.
- The exception is a link to the first reply somebody has not read yet, when newer visible replies follow
  it. It cannot be told apart from Discourse resuming where they left off, so the marked reply stays hidden.

Private messages are marked too, unless everybody else in them is staff. This way a shadowbanned user can
still reach staff.

A shadowban lasts a month at most. Somebody who should stay away for longer should be suspended, and told so.
Staff cannot be shadowbanned. Starting and lifting a shadowban is recorded in the staff action log.

## Shadowbanning somebody

Use "Shadowban user" in the wrench menu of one of their posts, or on their admin page (Admin → Users). Pick an
end date and give a reason. The admin page also shows the current shadowban, and lets you lift it early.

## Settings

| Setting | Effect |
| --- | --- |
| `shadowban_enabled` | Turns the plugin on or off. While off, everything is visible and nothing is marked. |
| `shadowban_show_to_staff` | Shows marked posts to admins and moderators. |
| `shadowban_allow_moderators` | Lets moderators start and lift shadowbans. Otherwise only admins can. |

## What is not hidden

- Chat messages, likes and reactions.
- The user's avatar among a topic's participants.
- Topic addresses in `sitemap.xml`.

[plugin]: https://meta.discourse.org/t/install-a-plugin/19157
