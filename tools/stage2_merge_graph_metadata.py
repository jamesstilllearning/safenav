"""Stage 2: Enrich navigation_graph.json with evidence-backed metadata.

- Add "type" to each edge, copied from edge_mapping.json (data already exists there;
  the main graph JSON simply never carried it). This is metadata, not a new connection.
- Add "verified": false to each node, since all building_id/floor_id assignments are
  provisional (spatial heuristic, no SVG text elements to confirm them). Marking them
  unverified is honest about the data's provenance; it does not fabricate anything.

Run from the repo root: python tools/stage2_merge_graph_metadata.py
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NAV_DIR = ROOT / "assets" / "maps" / "navigation"

GRAPH = NAV_DIR / "navigation_graph.json"
EDGE_MAP = NAV_DIR / "edge_mapping.json"


def main() -> None:
    with open(GRAPH, "r", encoding="utf-8") as f:
        graph = json.load(f)

    with open(EDGE_MAP, "r", encoding="utf-8") as f:
        edge_map = json.load(f)

    # Build edge_id -> type lookup from edge_mapping.json.
    edge_types: dict[str, str] = {}
    for entry in edge_map.get("mapping", []):
        edge_types[entry["edge_id"]] = entry.get("type", "")

    # Add "type" to each edge in the graph (from edge_mapping data).
    edges = graph.get("edges", [])
    missing_type = 0
    for edge in edges:
        eid = edge["id"]
        if "type" not in edge:
            edge["type"] = edge_types.get(eid, "")
            if not edge["type"]:
                missing_type += 1

    # Add "verified": false to each node (provisional building/floor assignment).
    nodes = graph.get("nodes", [])
    for node in nodes:
        if "verified" not in node:
            node["verified"] = False

    graph["edges"] = edges
    graph["nodes"] = nodes

    # Re-emit counts for the summary block (keep consistent).
    graph["node_count"] = len(nodes)
    graph["edge_count"] = len(edges)

    with open(GRAPH, "w", encoding="utf-8") as f:
        json.dump(graph, f, indent=2)
        f.write("\n")

    print(f"Nodes: {len(nodes)} (all marked verified=false)")
    print(f"Edges: {len(edges)} (type field added; {missing_type} without a type in edge_mapping)")


if __name__ == "__main__":
    main()
