# preserve-comments

One skill that keeps your comments where they are.

Coding agents can drop comments while they change the code next to them: the reason behind a
workaround, a warning, a section header, a commented-out setting. This skill has the agent note the
comments before an edit, change only what the task needs, and compare the result at the end. A
comment that the change makes false is corrected in place, not deleted.

It is plain text: it runs no code and makes no network calls. It is used whenever an edit touches
commented code, in any language.
