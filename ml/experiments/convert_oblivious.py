import json

def flatten_oblivious_tree(tree, tree_id):
    splits = tree["splits"]
    leaf_values = tree["leaf_values"]
    D = len(splits)
    
    nodes = []
    leaves = []
    
    # In CatBoost, splits are usually bottom-up. So splits[-1] is root.
    # Level 0 is root, Level D-1 is the lowest split.
    # At level d (0 to D-1), there are 2^d nodes.
    # They all share the same split condition: splits[D - 1 - d]
    
    node_counter = 0
    
    for d in range(D):
        split = splits[D - 1 - d]
        feat_idx = split["float_feature_index"]
        border = split["border"]
        
        for i in range(2**d):
            node_id = node_counter
            node_counter += 1
            
            left_child = node_counter + 2**d - 1 + (i * 2) - i
            # wait, if node_id is at level d, index i (0..2^d-1)
            # Its children are at level d+1, indices 2i and 2i+1
            # In a full binary tree with 0-based BFS indexing:
            left_id = 2 * node_id + 1
            right_id = 2 * node_id + 2
            
            nodes.append((
                tree_id,
                node_id,
                feat_idx,
                border,
                "BRANCH_GT", # CatBoost uses > for right child
                right_id, # True node
                left_id,  # False node
            ))
            
    # Leaves are at level D. There are 2^D leaves.
    # In a full binary tree, leaf node IDs start at 2^D - 1.
    start_leaf_id = 2**D - 1
    for i, val in enumerate(leaf_values):
        node_id = start_leaf_id + i
        leaves.append((
            tree_id,
            node_id,
            0, # target_id
            val
        ))
        
    return nodes, leaves

with open("data/test.json") as f:
    j = json.load(f)
t = j["oblivious_trees"][0]
n, l = flatten_oblivious_tree(t, 0)
print(f"Nodes: {len(n)}, Leaves: {len(l)}")
