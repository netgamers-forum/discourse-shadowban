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

Staff see "This message was sent while shadowbanned. It should be ignored." in red next to the author of a
marked post, whenever they can see the post. This does not depend on who is allowed to shadowban.

Private messages are marked too, unless everybody else in them is staff. This way a shadowbanned user can
still reach staff.

Likes and reactions given during a shadowban are never stored, except in private messages with only staff.
They look normal to the shadowbanned user, but only until the page is loaded again.

A shadowban lasts a month at most. Somebody who should stay away for longer should be suspended, and told so.
Staff cannot be shadowbanned. Starting and lifting a shadowban is recorded in the staff action log.

## Shadowbanning somebody

Use "Shadowban" next to "Suspend" and "Silence" on the user's admin page (Admin → Users), or "Shadowban user" in
the wrench menu of one of their posts. Pick an end date and give a reason. The admin page also shows the current
shadowban, and lets you lift it early.

### Telling them afterwards

With `shadowban_send_message` on, the user gets a private message from the system user some time after the
shadowban ended. It says when they were shadowbanned, for how many days and why. The dialog warns staff
that the user will read the reason.

- Shadowbans started while the setting was off never send a message, because staff were told that the reason
  is private.
- Lifting a shadowban early counts as its end.
- If the user was shadowbanned again, the message waits until the delay has passed for that one too.
- Turning the setting off holds back messages that have not been sent. Those that are due go out if it is
  turned on again.

## Settings

| Setting | Effect |
| --- | --- |
| `shadowban_enabled` | Turns the plugin on or off. While off, everything is visible and nothing is marked. |
| `shadowban_show_to_staff` | Shows marked posts to admins and moderators. Otherwise they only see them through direct links. |
| `shadowban_allow_moderators` | Lets moderators start and lift shadowbans. Otherwise only admins can. |
| `shadowban_send_message` | Tells users about their shadowban after it ended. Off by default. |
| `shadowban_message_delay_days` | Days between the end and the message, from 30 (default) to 60. |

## What is not hidden

- Chat messages and their reactions.
- The user's avatar among a topic's participants.
- Topic addresses in `sitemap.xml`.

## To be improved

- Reactions given during a shadowban disappear for their author when the page is loaded again, or when
  somebody else reacts to the same post. Storing them, marked like posts are, would avoid this.

[plugin]: https://meta.discourse.org/t/install-a-plugin/19157
