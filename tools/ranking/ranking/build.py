import argparse
from pathlib import Path

import pandas as pd

from . import data, hazard, rulebased, scenarios, simulator
from .features import FEATURE_NAMES

LABEL_COLUMNS = [
    "sim_utility",
    "sim_utility_clean",
    "sim_rank",
    "rule_score",
    "rule_rank",
]
COMPONENT_COLUMNS = [
    "shelter_hazard",
    "route_hazard",
    "crowding",
    "unmet_needs",
    "unmet_critical",
    "delay",
    "comfort",
]


def scenario_frame(ctx, world, sc, noise=True):
    routes = scenarios.scenario_routes(ctx, sc)
    rows = scenarios.scenario_feature_rows(ctx, sc, routes)
    outcomes = simulator.simulate_scenario(ctx, world, sc, routes, noise=noise)
    rule_ranks = rulebased.rank_rows(rows)
    for row, out, rule_rank in zip(rows, outcomes, rule_ranks):
        row["sim_utility"] = out.utility
        row["sim_utility_clean"] = out.utility_clean
        row["sim_rank"] = out.rank
        row["rule_score"] = rulebased.evaluate_row(row)
        row["rule_rank"] = rule_rank
        for name in COMPONENT_COLUMNS:
            row["sim_" + name] = out.components[name]
        row["alert_name"] = sc.alert.level
        row["candidate_mode"] = sc.candidate_mode
    return rows


def build_table(ctx, world, scenario_list, noise=True):
    rows = []
    for sc in scenario_list:
        rows.extend(scenario_frame(ctx, world, sc, noise=noise))
    front = ["scenario_id", "cand_id"]
    cols = front + list(FEATURE_NAMES) + LABEL_COLUMNS + ["sim_" + c for c in COMPONENT_COLUMNS] + ["alert_name", "candidate_mode"]
    return pd.DataFrame(rows)[cols]


def main(argv=None):
    parser = argparse.ArgumentParser(prog="ranking.build")
    parser.add_argument("--n", type=int, default=2000)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--out", default=str(data.DEFAULT_DATA_DIR / "sim_dataset.csv.gz"))
    parser.add_argument("--refresh-snapshot", action="store_true")
    args = parser.parse_args(argv)
    ctx = data.load_context(refresh=args.refresh_snapshot)
    radii, source = hazard.load_radii()
    world = simulator.World(ctx, args.seed)
    scs = scenarios.generate_scenarios(ctx, args.n, args.seed, radii)
    table = build_table(ctx, world, scs)
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    table.to_csv(out, index=False)
    check = hazard.check_against_facts()
    print("scenarios", args.n, "rows", len(table), "radii", source, "facts check", check["status"], "->", out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
