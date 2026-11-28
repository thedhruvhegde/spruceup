"""Style-bible bevel family. Sizes in studs; pick by the part's smallest dimension."""
SMALL, MEDIUM, LARGE = 0.05, 0.1, 0.2


def size_for(min_dim: float) -> float:
    if min_dim < 0.5:
        return SMALL
    if min_dim <= 2.0:
        return MEDIUM
    return LARGE


def segments(hero: bool = False) -> int:
    return 3 if hero else 2
