# Grabbit

Peker du på noe i nettleseren og trykker **⌃⌥S**, så lastes det ned. Liten menylinje-app for Mac.

Støtter i dag Instagram, X/Twitter, Reddit, YouTube og Vimeo. Mer kommer, blant annet Behance og Pinterest.

Peker du på et innlegg i en liste, tas det. Ellers tas siden du står på. Snarveien virker i [Aside](https://aside.studio) (nettleseren). «Lagre kopiert lenke» i menyen virker uten.

## Krever
- Mac med Aside og kommandolinjeverktøyet `~/.local/bin/aside`
- Homebrew med `brew install gallery-dl yt-dlp ffmpeg`
- Xcode-verktøy: `xcode-select --install`

## Installer
```
git clone https://github.com/wiltrus/grabbit.git
cd grabbit
./install.sh                    # lagrer i ~/Documents/Grabbit
./install.sh ~/Documents/Ref    # eller i en annen mappe
```
Kjør `install.sh` på nytt for å oppdatere eller bytte mappe. Første gang spør macOS om tilgang til mappen.

## Bruk
- **⌃⌥S** i Aside: laster ned det du peker på.
- Menyikonet: «Lagre kopiert lenke», «Lagre kopiert bilde» og «Åpne lagringsmappen».
- Ikonet viser ↓ mens noe lastes, ✓ når det er lagret og ! ved feil.

## Begrensninger
- Snarveien virker bare i Aside.
- YouTube lastes ned som H.264 opptil 1080p. VP9 konverteres tapsfritt til H.264.
- DRM-beskyttede og private videoer kan ikke lastes ned.
- Last bare ned det du har lov til å bruke. Respekter opphavsrett.

## Avinstaller
```
launchctl bootout gui/$(id -u)/no.wiltrus.grabbit
rm -rf ~/Applications/Grabbit.app ~/Library/LaunchAgents/no.wiltrus.grabbit.plist "$HOME/Library/Application Support/Grabbit"
```
