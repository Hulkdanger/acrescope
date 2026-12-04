#!/usr/bin/env python3
"""
Export CatBoost_r9_BAG_L1 to ONNX for low-latency inference.

Loads the trained model from AutoGluon's model store, serializes it to
CatBoost's JSON format (no pickle in the export path), then constructs
an ONNX graph using the TreeEnsembleRegressor operator + Sigmoid to
handle the non-symmetric (Depthwise) tree structure that CatBoost's
native ONNX exporter cannot process.

Input  : float32 tensor [batch_size, 10]
           features = [precip_anomaly_mm, soil_moisture_90_60d, ndvi_14d, lst_anomaly_celsius, is_winter, is_spring, is_summer, is_fall, wind_u_14d, wind_v_14d]
Output : acrescope_risk.onnx
"""

import json
import sys
import tempfile
import time
from pathlib import Path

import numpy as np
import onnx
from onnx import TensorProto, helper

# ── Configuration ─────────────────────────────────────────────────────
# Auto-detect the latest AutoGluon run, or override with an explicit path.
AG_MODEL_DIR = "AutogluonModels/ag-20260612_163516"
TARGET_MODEL = "CatBoost_BAG_L1"  # resolved at runtime: best L1 model from leaderboard
OUTPUT_ONNX = "model/acrescope_risk.onnx"

NUM_FEATURES = 10
FEATURE_NAMES = [
    "precip_anomaly_mm",
    "soil_moisture_90_60d",
    "ndvi_14d",
    "lst_anomaly_celsius",
    "is_winter",
    "is_spring",
    "is_summer",
    "is_fall",
    "wind_u_14d",
    "wind_v_14d",
]




# ── Tree-flattening helpers ───────────────────────────────────────────

def _flatten_tree(tree, tree_id):
    splits = tree["splits"]
    leaf_values = tree["leaf_values"]
    D = len(splits)
    nodes = []
    leaves = []
    
    for d in range(D):
        split = splits[D - 1 - d]
        feat_idx = split["float_feature_index"]
        border = split["border"]
        
        for i in range(2**d):
            node_id = 2**d - 1 + i
            left_id = 2 * node_id + 1
            right_id = 2 * node_id + 2
            
            nodes.append((
                tree_id,
                node_id,
                feat_idx,
                border,
                "BRANCH_GT",
                right_id,
                left_id,
            ))
            
    start_leaf_id = 2**D - 1
    for i, val in enumerate(leaf_values):
        node_id = start_leaf_id + i
        nodes.append((
            tree_id,
            node_id,
            0,
            0.0,
            "LEAF",
            0,
            0,
        ))
        leaves.append((
            tree_id,
            node_id,
            0,
            val
        ))
        
    return nodes, leaves


def catboost_json_to_onnx(model_json, feature_names, output_path):
    """Build an ONNX model from a CatBoost JSON dict."""
    trees = model_json.get("oblivious_trees", model_json.get("trees"))
    scale = model_json["scale_and_bias"][0]
    bias = model_json["scale_and_bias"][1][0]
    n_features = len(feature_names)

    all_nodes = []
    all_leaves = []
    for tid, tree in enumerate(trees):
        nodes, leaves = _flatten_tree(tree, tid)
        all_nodes.extend(nodes)
        all_leaves.extend(leaves)

    # -- TreeEnsembleRegressor attributes --
    attrs = {
        "name": "tree_ensemble",
        "aggregate_function": "SUM",
        "n_targets": 1,
        "post_transform": "NONE",
        "base_values": [float(bias)],
        "nodes_treeids":                [n[0] for n in all_nodes],
        "nodes_nodeids":                [n[1] for n in all_nodes],
        "nodes_featureids":             [n[2] for n in all_nodes],
        "nodes_values":                 [n[3] for n in all_nodes],
        "nodes_modes":                  [n[4] for n in all_nodes],
        "nodes_truenodeids":            [n[5] for n in all_nodes],
        "nodes_falsenodeids":           [n[6] for n in all_nodes],
        "nodes_hitrates":               [1.0]  * len(all_nodes),
        "nodes_missing_value_tracks_true": [0] * len(all_nodes),
        "target_treeids":   [lf[0] for lf in all_leaves],
        "target_nodeids":   [lf[1] for lf in all_leaves],
        "target_ids":       [lf[2] for lf in all_leaves],
        "target_weights":   [lf[3] for lf in all_leaves],
    }

    # Apply scale to leaf weights (scale_and_bias[0])
    if scale != 1.0:
        attrs["target_weights"] = [w * scale for w in attrs["target_weights"]]

    # -- ONNX graph construction --
    features_in = helper.make_tensor_value_info(
        "features", TensorProto.FLOAT, [None, n_features],
    )

    tree_node = helper.make_node(
        "TreeEnsembleRegressor",
        inputs=["features"],
        outputs=["raw_score"],
        domain="ai.onnx.ml",
        **attrs,
    )

    reshape_const = helper.make_node(
        "Constant", inputs=[], outputs=["neg_one"],
        value=helper.make_tensor("neg_one_val", TensorProto.INT64, [1], [-1]),
    )

    reshape_node = helper.make_node(
        "Reshape", inputs=["raw_score", "neg_one"], outputs=["raw_score_flat"],
    )

    sigmoid_node = helper.make_node(
        "Sigmoid", inputs=["raw_score_flat"], outputs=["prob_positive"],
    )

    one_const = helper.make_node(
        "Constant", inputs=[], outputs=["one"],
        value=helper.make_tensor("one_val", TensorProto.FLOAT, [1], [1.0]),
    )

    sub_node = helper.make_node(
        "Sub", inputs=["one", "prob_positive"], outputs=["prob_negative"],
    )

    unsqueeze_pos = helper.make_node(
        "Unsqueeze", inputs=["prob_positive", "axis_1"], outputs=["prob_pos_2d"],
    )
    unsqueeze_neg = helper.make_node(
        "Unsqueeze", inputs=["prob_negative", "axis_1"], outputs=["prob_neg_2d"],
    )
    axis_const = helper.make_node(
        "Constant", inputs=[], outputs=["axis_1"],
        value=helper.make_tensor("axis_val", TensorProto.INT64, [1], [1]),
    )

    concat_node = helper.make_node(
        "Concat", inputs=["prob_neg_2d", "prob_pos_2d"],
        outputs=["probabilities"], axis=1,
    )

    argmax_node = helper.make_node(
        "ArgMax", inputs=["probabilities"], outputs=["label_raw"], axis=1,
    )
    squeeze_label = helper.make_node(
        "Squeeze", inputs=["label_raw", "axis_1"], outputs=["label"],
    )

    prob_out = helper.make_tensor_value_info(
        "probabilities", TensorProto.FLOAT, [None, 2],
    )
    label_out = helper.make_tensor_value_info(
        "label", TensorProto.INT64, [None],
    )

    graph = helper.make_graph(
        [
            tree_node, reshape_const, reshape_node,
            sigmoid_node, one_const, sub_node,
            axis_const, unsqueeze_neg, unsqueeze_pos,
            concat_node, argmax_node, squeeze_label,
        ],
        "acrescope_risk",
        [features_in],
        [label_out, prob_out],
    )

    opset_imports = [
        helper.make_opsetid("", 18),
        helper.make_opsetid("ai.onnx.ml", 3),
    ]

    model = helper.make_model(graph, opset_imports=opset_imports)
    model.doc_string = (
        "Locust-swarm risk classifier. "
        "Input: [precip_anomaly_mm, soil_moisture_90_60d, ndvi_14d, lst_anomaly_celsius, is_winter, is_spring, is_summer, is_fall, wind_u_14d, wind_v_14d]"
    )
    model.producer_name = "04b_export_onnx.py"

    onnx.checker.check_model(model)
    onnx.save(model, output_path)


# ── Main ──────────────────────────────────────────────────────────────

def main() -> None:
    from autogluon.tabular import TabularPredictor

    ag_path = Path(AG_MODEL_DIR)
    if not ag_path.exists():
        sys.exit(f"ERROR: AutoGluon model directory not found: {ag_path.resolve()}")

    print(f"Loading AutoGluon predictor from: {ag_path}")
    predictor = TabularPredictor.load(str(ag_path))

    # Resolve target model: best L1 model from leaderboard
    target = TARGET_MODEL
    if target is None:
        lb = predictor.leaderboard(silent=True)
        target = lb[lb["stack_level"] == 1].iloc[0]["model"]
        print(f"Auto-selected best L1 model: {target}")

    bag_model = predictor._trainer.load_model(target)
    print(f"Loaded bagged model: {target}  ({len(bag_model.models)} folds)")

    child = bag_model.load_child(bag_model.models[0])
    cb_model = child.model
    print(f"Extracted CatBoost model from fold: {bag_model.models[0]}")
    print(f"  Trees          : {cb_model.tree_count_}")
    print(f"  Feature names  : {cb_model.feature_names_}")

    n_feats = len(cb_model.feature_names_)
    assert n_feats == NUM_FEATURES, (
        f"Expected {NUM_FEATURES} features, got {n_feats}"
    )

    # Serialize to JSON (CatBoost's lossless non-pickle format)
    with tempfile.NamedTemporaryFile(suffix=".json", mode="w+", delete=False) as f:
        json_path = f.name
    cb_model.save_model(json_path, format="json")
    with open(json_path) as f:
        model_json = json.load(f)
    Path(json_path).unlink()

    print(f"  Scale & bias   : scale={model_json['scale_and_bias'][0]}, "
          f"bias={model_json['scale_and_bias'][1][0]}")

    # Build ONNX model
    catboost_json_to_onnx(model_json, FEATURE_NAMES, OUTPUT_ONNX)

    onnx_size = Path(OUTPUT_ONNX).stat().st_size
    print(f"\nONNX model saved → {OUTPUT_ONNX}  ({onnx_size / 1024:.1f} KB)")

    # ── Validate & benchmark with ONNX Runtime ───────────────────────
    try:
        import onnxruntime as ort
    except ImportError:
        print(
            "\nonnxruntime not installed — skipping validation.\n"
            "Install with:  pip install onnxruntime"
        )
        return

    sess_opts = ort.SessionOptions()
    sess_opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
    sess_opts.intra_op_num_threads = 1
    sess_opts.inter_op_num_threads = 1
    sess_opts.enable_cpu_mem_arena = True

    sess = ort.InferenceSession(
        OUTPUT_ONNX,
        sess_opts,
        providers=["CPUExecutionProvider"],
    )

    inp = sess.get_inputs()[0]
    print(f"\nONNX input  : name={inp.name!r}, shape={inp.shape}, type={inp.type}")
    for out in sess.get_outputs():
        print(f"ONNX output : name={out.name!r}, shape={out.shape}, type={out.type}")

    # Cross-check against CatBoost's own predictions
    rng = np.random.default_rng(42)
    test_samples = rng.standard_normal((5, NUM_FEATURES)).astype(np.float32)

    cb_probs = cb_model.predict_proba(test_samples)[:, 1]
    onnx_results = sess.run(None, {inp.name: test_samples})
    onnx_probs = onnx_results[1][:, 1]

    print(f"\nCross-validation (5 random samples):")
    print(f"  CatBoost probs : {np.round(cb_probs, 6)}")
    print(f"  ONNX probs     : {np.round(onnx_probs, 6)}")
    print(f"  Max abs diff   : {np.max(np.abs(cb_probs - onnx_probs)):.2e}")

    # Latency benchmark (single-sample)
    sample = rng.standard_normal((1, NUM_FEATURES)).astype(np.float32)
    n_warmup, n_iter = 200, 2000

    for _ in range(n_warmup):
        sess.run(None, {inp.name: sample})

    t0 = time.perf_counter()
    for _ in range(n_iter):
        sess.run(None, {inp.name: sample})
    elapsed = time.perf_counter() - t0

    print(f"\nLatency benchmark ({n_iter} single-sample inferences):")
    print(f"  Total    : {elapsed * 1e3:.1f} ms")
    print(f"  Per call : {elapsed / n_iter * 1e6:.1f} µs")

    print("\nDone.")


if __name__ == "__main__":
    main()
