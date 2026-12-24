# Contributing

Bug reports and pull requests are welcome. For a bigger change, open an issue first.

1. Change the code. `Core.swift` finds and deletes, `Tools.swift` lists what is installed, `Stores.swift` and `Market.swift` read the stores, `CLI.swift` is the command. The rest is mostly the interface.
2. Run `./build.sh app /tmp/shed`. It builds and runs the self-test.
3. Open a pull request. Add a screenshot if it changes how something looks.

Rules that keep people's work safe:

- Whatever Shed cannot check is not safe to delete.
- Code that deletes or edits someone's files needs a check in the self-test.
- No dependencies. macOS and Swift bring what is needed.
- Apps install only from their official source.

To try something without touching your own files, use a throwaway home folder:

```sh
HOME=/tmp/home CFFIXED_USER_HOME=/tmp/home /tmp/shed/Shed.app/Contents/MacOS/Shed cli status
```

Homebrew installs and temp folders still belong to the real Mac.
