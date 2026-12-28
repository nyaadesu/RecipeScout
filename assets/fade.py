"""Draws RecipeScout/Fade.tga: black, solid in the middle, fading out softly at the edges. Run from the repository folder."""
import struct

N = 64


def soft(i):
    x = min(i, N - 1 - i) / (N / 2 - 1)
    return x * x * (3 - 2 * x)


with open("RecipeScout/Fade.tga", "wb") as f:
    f.write(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, N, N, 32, 0x28))
    for y in range(N):
        for x in range(N):
            f.write(bytes((0, 0, 0, round(255 * soft(x) * soft(y)))))
