# Refreshable for Mac

The menu bar app's full source. It opens no network connections of its own. To read your plan limits it runs Claude Code's `/usage` command, which asks Anthropic and uses no tokens.

Build it yourself (Apple silicon, macOS 14 or later, with Apple's Command Line Tools):

    sh app/build.sh

This makes `Refreshable.app` in the folder above `app`. An app you build yourself opens without the "unidentified developer" step.

Not affiliated with Anthropic.
