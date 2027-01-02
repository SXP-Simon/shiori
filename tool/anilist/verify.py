"""Check client operations against AniList without issuing any of them.

Install graphql-core 3.2.6. Use --schema for offline validation or --fetch
to obtain the public type definitions once, without a viewer or credentials.
The Flutter fixture writes only synthetic test requests to the input directory.
"""

import argparse
import json
from pathlib import Path
from urllib.request import Request, urlopen

from graphql import (
    build_client_schema,
    build_schema,
    get_introspection_query,
    get_operation_ast,
    parse,
    validate,
)
from graphql.execution.values import get_variable_values


def fetch_schema(path: Path):
    request = Request(
        "https://graphql.anilist.co",
        data=json.dumps(
            {"query": get_introspection_query(descriptions=False)}
        ).encode(),
        headers={
            "Accept": "application/json",
            "Content-Type": "application/json",
            "User-Agent": "Shiori schema check (github.com/umbrae-lab/shiori)",
        },
    )
    with urlopen(request, timeout=30) as response:
        body = json.load(response)
    if body.get("errors") or "__schema" not in (body.get("data") or {}):
        raise SystemExit("AniList did not return a complete schema")
    path.write_text(json.dumps(body["data"]), encoding="utf-8")


def check(schema, directory: Path):
    operations = {}
    errors = set()
    requests = 0
    for path in sorted(directory.glob("*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        query = data["query"]
        requests += 1
        if query not in operations:
            document = parse(query)
            operation = get_operation_ast(document)
            if operation is None:
                raise SystemExit("Expected a single operation per request")
            operations[query] = operation
            for error in validate(schema, document):
                errors.add(str(error))
        values = get_variable_values(
            schema, operations[query].variable_definitions, data.get("variables") or {}
        )
        if isinstance(values, list):
            errors.update(str(error) for error in values)
    if not operations:
        raise SystemExit("No captured operations. Check SHIORI_ANILIST_CONTRACTS.")
    mutations = sum(op.operation.value == "mutation" for op in operations.values())
    print(
        f"{len(operations)} operations ({mutations} mutations), "
        f"{requests} test inputs, {len(errors)} validation errors"
    )
    if errors:
        raise SystemExit("\n\n".join(sorted(errors)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--fetch", type=Path)
    source.add_argument("--schema", type=Path)
    parser.add_argument("directory", type=Path, nargs="?")
    args = parser.parse_args()
    if args.fetch:
        fetch_schema(args.fetch)
    path = args.schema or args.fetch
    text = path.read_text(encoding="utf-8")
    if path.suffix == ".json":
        data = json.loads(text)
        schema = build_client_schema(data.get("data", data))
    else:
        schema = build_schema(text)
    print(f"Loaded {len(schema.type_map)} schema types")
    if args.directory:
        check(schema, args.directory)


if __name__ == "__main__":
    main()
