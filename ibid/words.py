"""Small wording helpers shared by the server's messages."""


def count(n: int, word: str, plural: str | None = None) -> str:
    """'1 report', '3 reports', '2 entries' (count(2, 'entry', 'entries'))."""
    return f"{n} {word if n == 1 else (plural or word + 's')}"
