import argparse
import sys

from . import dataset


def build_parser():
    parser = argparse.ArgumentParser(prog="python -m ranking")
    sub = parser.add_subparsers(dest="command", required=True)
    t = sub.add_parser("train", help="generate scenarios, split, tune and train the rankers")
    t.add_argument("--scenarios", type=int, default=dataset.N_SCENARIOS)
    t.add_argument("--reuse-dataset", action="store_true")
    e = sub.add_parser("evaluate", help="held-out metrics with bootstrap intervals")
    e.add_argument("--boot", type=int, default=1000)
    sub.add_parser("export", help="write model/ranker*.json and model/golden*.json")
    sub.add_parser("backtest", help="replay the 2010 Merapi escalation")
    a = sub.add_parser("all", help="train, evaluate, export and backtest")
    a.add_argument("--scenarios", type=int, default=dataset.N_SCENARIOS)
    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)
    from . import backtest, evaluate, export, train

    if args.command in ("train", "all"):
        report = train.run_train(args.scenarios, reuse=getattr(args, "reuse_dataset", False))
        print("trained, label_source:", report["label_source"])
    if args.command in ("evaluate", "all"):
        evaluate.run_evaluate(getattr(args, "boot", evaluate.N_BOOT))
    if args.command in ("export", "all"):
        for path in export.run_export():
            print("wrote", path)
    if args.command in ("backtest", "all"):
        backtest.run_backtest()
    return 0


if __name__ == "__main__":
    sys.exit(main())
