"""Convert MovieLens 1M .dat files (Latin-1, ::) to UTF-8 CSV for Neo4j LOAD CSV."""
import csv
import re
from pathlib import Path

DATA_DIR = Path("data/ml-1m")
IMPORT_DIR = Path("import")

YEAR_RE = re.compile(r"\((\d{4})\)\s*$")


def convert_users() -> int:
    src = DATA_DIR / "users.dat"
    dst = IMPORT_DIR / "users.csv"
    count = 0
    with open(src, encoding="latin-1") as f_in, open(
        dst, "w", newline="", encoding="utf-8"
    ) as f_out:
        writer = csv.writer(f_out)
        writer.writerow(["userId", "gender", "age", "occupation"])
        for line in f_in:
            parts = line.strip().split("::")
            writer.writerow(parts[:4])
            count += 1
    return count


def convert_ratings() -> int:
    src = DATA_DIR / "ratings.dat"
    dst = IMPORT_DIR / "ratings.csv"
    count = 0
    with open(src, encoding="latin-1") as f_in, open(
        dst, "w", newline="", encoding="utf-8"
    ) as f_out:
        writer = csv.writer(f_out)
        writer.writerow(["userId", "movieId", "rating", "timestamp"])
        for line in f_in:
            parts = line.strip().split("::")
            writer.writerow(parts)
            count += 1
    return count


def convert_movies() -> int:
    src = DATA_DIR / "movies.dat"
    dst = IMPORT_DIR / "movies.csv"
    genres_set: set[str] = set()
    count = 0
    with open(src, encoding="latin-1") as f_in, open(
        dst, "w", newline="", encoding="utf-8"
    ) as f_out:
        writer = csv.writer(f_out)
        writer.writerow(["movieId", "title", "genres", "year"])
        for line in f_in:
            parts = line.strip().split("::")
            movie_id, title, genres = parts[0], parts[1], parts[2]
            match = YEAR_RE.search(title)
            year = match.group(1) if match else ""
            writer.writerow([movie_id, title, genres, year])
            for g in genres.split("|"):
                if g:
                    genres_set.add(g)
            count += 1

    genres_dst = IMPORT_DIR / "genres.csv"
    with open(genres_dst, "w", newline="", encoding="utf-8") as f_out:
        writer = csv.writer(f_out)
        writer.writerow(["name"])
        for name in sorted(genres_set):
            writer.writerow([name])

    return count


def main() -> None:
    if not DATA_DIR.exists():
        raise SystemExit(
            f"Data directory not found: {DATA_DIR}. "
            "Unpack ml-1m.zip to data/ml-1m/ first."
        )
    IMPORT_DIR.mkdir(parents=True, exist_ok=True)

    users = convert_users()
    ratings = convert_ratings()
    movies = convert_movies()
    print(f"users:   {users}")
    print(f"movies:  {movies}")
    print(f"ratings: {ratings}")
    print(f"CSV written to {IMPORT_DIR.resolve()}")


if __name__ == "__main__":
    main()
