namespace Crosspipe.Canvas {

    public class AutoLayout {

        private const double SOURCE_X = 50.0;
        private const double START_Y = 50.0;
        private const double VERTICAL_PADDING = 20.0;
        private const double GROUP_GAP = 40.0;
        private const double HORIZONTAL_GAP = 80.0;
        private const int ITERATIONS = 3;

        // Type priority: AUDIO=0, VIDEO=1, OTHER=2, MIDI=3
        private static int type_priority (Node node) {
            PortType type = PortType.OTHER;
            if (node.input_ports.size > 0) {
                type = node.input_ports[0].port_type;
            } else if (node.output_ports.size > 0) {
                type = node.output_ports[0].port_type;
            }
            switch (type) {
                case PortType.AUDIO: return 0;
                case PortType.VIDEO: return 1;
                case PortType.OTHER: return 2;
                case PortType.MIDI:  return 3;
                default:             return 2;
            }
        }

        public static void apply (Gee.Collection<Node> nodes, Gee.ArrayList<Connection> connections) {
            // Partition into sources and sinks
            var sources = new Gee.ArrayList<Node> ();
            var sinks = new Gee.ArrayList<Node> ();

            foreach (var node in nodes) {
                if (node.is_sink) {
                    sinks.add (node);
                } else {
                    sources.add (node);
                }
            }

            if (sources.size == 0 && sinks.size == 0) return;

            // Build adjacency: for each node, list of connected nodes in the opposite layer
            var source_to_sinks = new Gee.HashMap<uint, Gee.ArrayList<Node>> ();
            var sink_to_sources = new Gee.HashMap<uint, Gee.ArrayList<Node>> ();

            foreach (var src in sources) {
                source_to_sinks[src.node_id] = new Gee.ArrayList<Node> ();
            }
            foreach (var snk in sinks) {
                sink_to_sources[snk.node_id] = new Gee.ArrayList<Node> ();
            }

            foreach (var conn in connections) {
                if (conn.source_port == null || conn.target_port == null) continue;

                var src_node = conn.source_port.parent_node;
                var tgt_node = conn.target_port.parent_node;
                if (src_node == null || tgt_node == null) continue;

                // source_port is OUTPUT, target_port is INPUT
                // src_node is a source, tgt_node is a sink (typically)
                if (!src_node.is_sink && tgt_node.is_sink) {
                    if (source_to_sinks.has_key (src_node.node_id) &&
                        sink_to_sources.has_key (tgt_node.node_id)) {
                        source_to_sinks[src_node.node_id].add (tgt_node);
                        sink_to_sources[tgt_node.node_id].add (src_node);
                    }
                } else if (src_node.is_sink && !tgt_node.is_sink) {
                    // Reversed direction
                    if (source_to_sinks.has_key (tgt_node.node_id) &&
                        sink_to_sources.has_key (src_node.node_id)) {
                        source_to_sinks[tgt_node.node_id].add (src_node);
                        sink_to_sources[src_node.node_id].add (tgt_node);
                    }
                }
            }

            // Initial sort by type priority
            sources.sort ((a, b) => type_priority (a) - type_priority (b));
            sinks.sort ((a, b) => type_priority (a) - type_priority (b));

            // Barycenter crossing minimization
            for (int iter = 0; iter < ITERATIONS; iter++) {
                // Left to right: reorder sinks based on connected sources' positions
                barycenter_sort (sinks, sink_to_sources, sources);
                // Right to left: reorder sources based on connected sinks' positions
                barycenter_sort (sources, source_to_sinks, sinks);
            }

            // Compute source right edge: right-align sources so output ports line up
            double max_source_width = 0.0;
            foreach (var src in sources) {
                max_source_width = double.max (max_source_width, src.width);
            }
            double source_right_edge = SOURCE_X + max_source_width;
            double sink_x = source_right_edge + HORIZONTAL_GAP;

            // Assign coordinates - sources right-aligned, sinks left-aligned
            assign_positions_right_aligned (sources, source_right_edge);
            assign_positions (sinks, sink_x);
        }

        private static void barycenter_sort (Gee.ArrayList<Node> layer,
                                              Gee.HashMap<uint, Gee.ArrayList<Node>> adjacency,
                                              Gee.ArrayList<Node> opposite_layer) {
            // Build index map for opposite layer
            var index_map = new Gee.HashMap<uint, int> ();
            for (int i = 0; i < opposite_layer.size; i++) {
                index_map[opposite_layer[i].node_id] = i;
            }

            // Compute barycenter for each node
            var bary = new Gee.HashMap<uint, double?> ();
            foreach (var node in layer) {
                var neighbors = adjacency.has_key (node.node_id) ? adjacency[node.node_id] : null;
                if (neighbors != null && neighbors.size > 0) {
                    double sum = 0.0;
                    int count = 0;
                    foreach (var nb in neighbors) {
                        if (index_map.has_key (nb.node_id)) {
                            sum += (double) index_map[nb.node_id];
                            count++;
                        }
                    }
                    bary[node.node_id] = (count > 0) ? sum / count : double.MAX;
                } else {
                    bary[node.node_id] = double.MAX;
                }
            }

            // Stable sort by (type_priority, barycenter)
            layer.sort ((a, b) => {
                int ta = type_priority (a);
                int tb = type_priority (b);
                if (ta != tb) return ta - tb;

                double ba = bary.has_key (a.node_id) ? bary[a.node_id] : double.MAX;
                double bb = bary.has_key (b.node_id) ? bary[b.node_id] : double.MAX;
                if (ba < bb) return -1;
                if (ba > bb) return 1;
                return 0;
            });
        }

        // Right-align nodes so their right edges (output ports) line up
        private static void assign_positions_right_aligned (Gee.ArrayList<Node> layer, double right_edge) {
            double current_y = START_Y;
            int prev_group = -1;

            for (int i = 0; i < layer.size; i++) {
                var node = layer[i];
                int group = type_priority (node);

                if (prev_group >= 0 && group != prev_group) {
                    current_y += GROUP_GAP;
                }

                node.x = right_edge - node.width;
                node.y = current_y;
                current_y += node.height + VERTICAL_PADDING;
                prev_group = group;
            }
        }

        private static void assign_positions (Gee.ArrayList<Node> layer, double x_pos) {
            double current_y = START_Y;
            int prev_group = -1;

            for (int i = 0; i < layer.size; i++) {
                var node = layer[i];
                int group = type_priority (node);

                if (prev_group >= 0 && group != prev_group) {
                    current_y += GROUP_GAP;
                }

                node.x = x_pos;
                node.y = current_y;
                current_y += node.height + VERTICAL_PADDING;
                prev_group = group;
            }
        }
    }
}
