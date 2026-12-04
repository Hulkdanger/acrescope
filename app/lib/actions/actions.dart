import '/backend/backend.dart';
import '/flutter_flow/flutter_flow_util.dart';
import "package:supabase_google_map_library_s065pd/backend/schema/structs/index.dart"
    as supabase_google_map_library_s065pd_data_schema;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:collection/collection.dart';
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import 'package:flutter/material.dart';

Future pageLoad(BuildContext context) async {
  await queryLocustObservationsRecordOnce(
    singleRecord: true,
  ).then((s) => s.firstOrNull);
}
