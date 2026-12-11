"""Compose the pinned corpus with dotfiles' skill exclusions."""

import argparse
import json
from pathlib import Path
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, type=Path)
    parser.add_argument("--overlay", action="append", type=Path, default=[])
    parser.add_argument("--harness", required=True)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--with-niche", nargs="+", default=[])
    parser.add_argument("--exclude-skill", action="append", default=[])
    parser.add_argument("--exclude-niche-cli", action="append", default=[])
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    sys.path.insert(0, str(args.root / "scripts"))
    import compose_addenda
    import skilllib

    corpus = skilllib.load_corpus(args.root, args.overlay)
    failures = skilllib.errors(skilllib.validate(corpus))
    if failures:
        sys.exit(skilllib.format_problems(failures))
    excluded = set(args.exclude_niche_cli)
    excluded_names = set(args.exclude_skill)
    unknown_skills = sorted(excluded_names - {skill.name for skill in corpus.skills})
    if unknown_skills:
        sys.exit(f"--exclude-skill: not in the corpus: {', '.join(unknown_skills)}")
    niche_clis = {cli for skill in corpus.by_tier("niche") for cli in skill.requires_cli}
    unknown_clis = sorted(excluded - niche_clis)
    if unknown_clis:
        sys.exit(f"--exclude-niche-cli: no niche skill requires: {', '.join(unknown_clis)}")
    corpus.skills = [
        skill for skill in corpus.skills
        if skill.name not in excluded_names and (not skill.is_niche or excluded.isdisjoint(skill.requires_cli))
    ]
    selected = set(args.with_niche) & {skill.name for skill in corpus.by_tier("niche")}
    placed = compose_addenda.compose(
        corpus, corpus.config.harnesses[args.harness], args.out, selected, dry_run=args.dry_run
    )
    print(json.dumps({
        "fingerprint": skilllib.fingerprint(corpus.root, corpus.overlays),
        "placed": [{"name": entry.skill.name, "dest": entry.dest} for entry in placed],
    }))


if __name__ == "__main__":
    main()
