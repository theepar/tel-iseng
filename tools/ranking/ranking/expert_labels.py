import csv
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

CHOICES = ("A", "B", "EQUAL")
CONFIDENCE_RANGE = (1, 5)
REQUIRED_COLUMNS = ("pair_id", "scenario_id", "a_cand_id", "b_cand_id", "choice", "confidence", "rater_id")
LOCKED_COLUMNS = ("scenario_id", "scenario_text", "a_cand_id", "b_cand_id")
EMAIL_PATTERN = re.compile(r"[^@\s]+@[^@\s]+")
RATER_PATTERN = re.compile(r"^[A-Za-z0-9_-]{1,24}$")


class ExpertFileError(ValueError):
    def __init__(self, errors):
        self.errors = list(errors)
        super().__init__("; ".join(self.errors[:5]) + (" ..." if len(self.errors) > 5 else ""))


@dataclass
class ExpertLabels:
    rows: list = field(default_factory=list)
    n_rows: int = 0
    n_blank: int = 0
    errors: list = field(default_factory=list)

    @property
    def n_filled(self):
        return len(self.rows)

    @property
    def valid(self):
        return not self.errors

    def preferences(self):
        out = []
        for r in self.rows:
            if r["choice"] == "EQUAL":
                out.append(
                    {
                        "pair_id": r["pair_id"],
                        "scenario_id": r["scenario_id"],
                        "winner": None,
                        "loser": None,
                        "a": r["a_cand_id"],
                        "b": r["b_cand_id"],
                        "equal": True,
                        "weight": r["confidence"] / CONFIDENCE_RANGE[1],
                        "rater_id": r["rater_id"],
                    }
                )
                continue
            win, lose = (r["a_cand_id"], r["b_cand_id"]) if r["choice"] == "A" else (r["b_cand_id"], r["a_cand_id"])
            out.append(
                {
                    "pair_id": r["pair_id"],
                    "scenario_id": r["scenario_id"],
                    "winner": win,
                    "loser": lose,
                    "a": r["a_cand_id"],
                    "b": r["b_cand_id"],
                    "equal": False,
                    "weight": r["confidence"] / CONFIDENCE_RANGE[1],
                    "rater_id": r["rater_id"],
                }
            )
        return out

    def raters(self):
        return sorted({r["rater_id"] for r in self.rows})


def read_csv_rows(path):
    with open(path, newline="", encoding="utf-8-sig") as handle:
        reader = csv.DictReader(handle)
        header = reader.fieldnames or []
        rows = [dict(r) for r in reader]
    return header, rows


def _clean(value):
    return (value or "").strip()


def load_filled(path, template=None, strict=False):
    header, rows = read_csv_rows(path)
    result = ExpertLabels(n_rows=len(rows))
    missing = [c for c in REQUIRED_COLUMNS if c not in header]
    if missing:
        result.errors.append("missing columns: " + ", ".join(missing))
        if strict:
            raise ExpertFileError(result.errors)
        return result
    ref = {}
    if template is not None:
        t_header, t_rows = read_csv_rows(template)
        for r in t_rows:
            ref[_clean(r.get("pair_id"))] = r
    seen = set()
    for line_no, row in enumerate(rows, start=2):
        pair_id = _clean(row.get("pair_id"))
        choice = _clean(row.get("choice")).upper()
        confidence = _clean(row.get("confidence"))
        rater = _clean(row.get("rater_id"))
        if not pair_id:
            result.errors.append("line %d: pair_id is empty" % line_no)
            continue
        if not choice and not confidence and not rater:
            result.n_blank += 1
            continue
        problems = []
        if not choice:
            problems.append("choice is empty while confidence or rater_id is filled")
        elif choice not in CHOICES:
            problems.append("choice %r is not one of %s" % (row.get("choice"), "/".join(CHOICES)))
        conf_value = None
        if not confidence:
            problems.append("confidence is empty")
        else:
            try:
                conf_value = int(confidence)
            except ValueError:
                problems.append("confidence %r is not an integer" % confidence)
            else:
                if not CONFIDENCE_RANGE[0] <= conf_value <= CONFIDENCE_RANGE[1]:
                    problems.append("confidence %d is outside %d-%d" % (conf_value, *CONFIDENCE_RANGE))
        if not rater:
            problems.append("rater_id is empty")
        elif EMAIL_PATTERN.search(rater) or not RATER_PATTERN.match(rater):
            problems.append("rater_id must be a short code of letters, digits, dash or underscore, not a name or email")
        key = (pair_id, rater)
        if key in seen:
            problems.append("duplicate row for pair %s and rater %s" % key)
        seen.add(key)
        if ref:
            base = ref.get(pair_id)
            if base is None:
                problems.append("pair_id %s is not in the template" % pair_id)
            else:
                for col in LOCKED_COLUMNS:
                    if col in header and _clean(row.get(col)) != _clean(base.get(col)):
                        problems.append("column %s differs from the template" % col)
        if problems:
            result.errors.extend("line %d (%s): %s" % (line_no, pair_id, p) for p in problems)
            continue
        result.rows.append(
            {
                "pair_id": pair_id,
                "scenario_id": _clean(row.get("scenario_id")),
                "a_cand_id": _clean(row.get("a_cand_id")),
                "b_cand_id": _clean(row.get("b_cand_id")),
                "choice": choice,
                "confidence": conf_value,
                "rater_id": rater,
            }
        )
    if strict and result.errors:
        raise ExpertFileError(result.errors)
    return result


def describe(result):
    lines = [
        "rows in file: %d" % result.n_rows,
        "blank rows: %d" % result.n_blank,
        "valid filled rows: %d" % result.n_filled,
        "errors: %d" % len(result.errors),
        "raters: %s" % (", ".join(result.raters()) or "none"),
    ]
    if result.n_filled == 0:
        lines.append("no expert labels yet, the model has zero expert supervision")
    return "\n".join(lines)


def main(argv=None):
    import argparse

    parser = argparse.ArgumentParser(prog="ranking.expert_labels")
    parser.add_argument("path")
    parser.add_argument("--template")
    args = parser.parse_args(argv)
    result = load_filled(Path(args.path), Path(args.template) if args.template else None)
    print(describe(result))
    for err in result.errors:
        print("ERROR", err)
    return 0 if result.valid else 1


if __name__ == "__main__":
    sys.exit(main())
