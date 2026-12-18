"""Parity fixture: the same generator as PeptideTests/RepCountEngineTests
(same LCG, same Box-Muller call order), so the Python twin and the Swift
engine are held to the same cases.

    python3 tools/rep-count/test_repcount.py
"""
import math
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from repcount import count  # noqa: E402

M = 2 ** 64


class Rng:
    def __init__(self, state):
        self.state = state

    def next(self):
        self.state = (self.state * 6364136223846793005 + 1442695040888963407) % M
        return (self.state >> 11) / float(1 << 53)

    def uniform(self, a, b):
        return a + self.next() * (b - a)

    def gaussian(self, sd):
        u = max(self.next(), 1e-12)
        v = self.next()
        return sd * math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * v)


def make_set(reps, seed, noise=0.03, rate=50):
    rng = Rng(seed)
    samples, t = [], [0.0]

    def add(seconds, value):
        n = int(seconds * rate)
        for k in range(n):
            v = value(k / max(n, 1))
            samples.append((t[0], 0.1 + v * 0.8 + rng.gaussian(noise), -0.9 + v * 0.5 + rng.gaussian(noise), 0.3 + v * 0.2 + rng.gaussian(noise)))
            t[0] += 1 / rate

    add(3, lambda f: 0)
    add(0.8, lambda f: 0.15 * math.sin(f * math.pi))
    add(0.5, lambda f: 0)
    for _ in range(reps):
        up, top = rng.uniform(0.8, 1.3), rng.uniform(0, 0.6)
        down, bottom = rng.uniform(1.5, 2.5), rng.uniform(0, 0.4)
        add(up, lambda f: 0.35 * (1 - math.cos(f * math.pi)) / 2)
        add(top, lambda f: 0.35)
        add(down, lambda f: 0.35 * (1 + math.cos(f * math.pi)) / 2)
        add(bottom, lambda f: 0)
    add(0.8, lambda f: 0.15 * math.sin(f * math.pi))
    add(4, lambda f: 0)
    return samples


def main():
    failures = [(reps, seed, got) for reps in (3, 5, 8, 10, 12) for seed in range(1, 5)
                if (got := count(make_set(reps, reps * 100 + seed))) != reps]
    rng = Rng(7)
    noise = [(k / 50, rng.gaussian(0.02), rng.gaussian(0.02), rng.gaussian(0.02)) for k in range(500)]
    assert count(noise) is None, "noise counted"
    assert count([(k / 50, 0, -1, 0) for k in range(500)]) is None, "still wrist counted"
    assert count(make_set(5, 1)[:40]) is None, "short window counted"
    # Mid-set: the window ends during the reps, so nothing shows yet.
    full = make_set(8, 801)
    assert count(full[: len(full) - 300], settle=1.5) is None, "partial set counted"
    assert count(full, settle=1.5) == 8, "finished set not counted"
    assert not failures, failures
    print("ok")


if __name__ == "__main__":
    main()
