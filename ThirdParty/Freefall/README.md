# Freefall attribution

Mouse event construction in MouseControl.swift is adapted from Freefall's EventPoster.swift:
https://github.com/walidboulanouar/freefall/blob/main/app/Sources/FreefallClient/EventPoster.swift

The full reference checkout is in `~/Downloads/work/freefall`. Its companion,
executor and safety gate informed MacPulse's separate DesktopAgent implementation:
fresh screen observations, a visible cursor, user confirmation and target checks.
The Freefall Python brain is not bundled or run by MacPulse.

The upstream project is MIT licensed; see LICENSE. MacPulse uses its own local intent and confirmation flow.
