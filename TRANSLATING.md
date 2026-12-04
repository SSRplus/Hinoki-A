# Translating Hinoki

Hinoki is in English, Spanish, French, German, Italian, Brazilian Portuguese, Simplified Chinese and Japanese. Fixing a translation or adding a language needs no coding: every string lives in one plain text file per language.

## Where the text lives

```
vita3k/ios/localization/<language>.lproj/Localizable.strings
```

Each line pairs the English text (the key, on the left) with its translation:

```
"Download from PlayStation" = "Descargar de PlayStation";
```

- Leave the left side exactly as it is, and change only the right side.
- Keep `%@` and `%lld` (they're filled in with a name or a number), as many of each as the English has. Move them where your language needs them.
- Write `\"` for a quote mark inside the text.
- A string with no line in the file shows in English, so a language can be finished bit by bit.

## Fix a translation

1. Open your language's `Localizable.strings` on GitHub and tap the pencil to edit it.
2. Change the right side of the lines you want to fix.
3. Choose **Propose changes**, then **Create pull request**. Say what you changed and why.

## See what's missing

`.ci/l10n_missing.py <language>` lists the strings your language doesn't have yet, compared with the most complete translation. With `--stub` it prints them as lines ready to paste and translate:

```
python3 .ci/l10n_missing.py fr --stub
```

## Add a language

1. Create `vita3k/ios/localization/<code>.lproj/Localizable.strings`, using Apple's language code (`ko`, `ru`, `zh-Hant`, `pt-PT`…).
2. Fill it from `python3 .ci/l10n_missing.py <code> --stub`, translating the right side of each line.
3. Add the code to `CFBundleLocalizations` in `vita3k/ios/Info.plist.in`.
4. Open a pull request. A partial language is welcome; say how far you got.

Questions, or prefer to send a file instead of a pull request? Ask on the [Discord](https://discord.gg/qSRVgWz4q).

## A few style notes

- Use the words players see on the console and in iOS in your language (Settings, Files, JIT stays JIT).
- Keep it short and friendly; Hinoki talks to the player as "you".
- Game and system names (PS Vita, Nintendo 3DS, PlayStation) aren't translated.
