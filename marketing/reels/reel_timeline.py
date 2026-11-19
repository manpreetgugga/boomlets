"""One timeline for the teaser, shared by make_reels.py (pictures) and
make_audio.py (sound), so moving a cut moves its sound with it. Seconds."""

LOGO_OUT = 2.0                       # logo intro fades out by here
HOOK_WORDS = ["Pop.", "Blast.", "Win!"]
HOOK_TIMES = [2.1, 2.6, 3.25]        # last word lands after a short squash (anticipation)
BLAST = 3.75                         # plus-shaped blast wipes the hook away
CAROUSEL = 3.95                      # phone rises under the blast
SEG = 1.85                           # one feature screen
N_SCREENS = 4
EXIT = CAROUSEL + N_SCREENS * SEG - 0.1   # phone drops out (11.25)
END = 11.4                           # end card starts
DUR = END + 3.5                      # 14.9
COVER = 13.6                         # frame saved as the cover PNG


def screen_times():
    """When each feature screen arrives (the first rises in with the blast)."""
    return [CAROUSEL + k * SEG for k in range(N_SCREENS)]
