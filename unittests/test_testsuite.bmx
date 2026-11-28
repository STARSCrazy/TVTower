Include "test_base.bmx"
Include "test_audience.bmx"
Include "test_broadcast_sequence.bmx"
Include "test_broadcast_sequence_calculation.bmx"
Include "test_programmes.bmx"
Include "test_classicmode.bmx"
'TODO(classic-mode): outdated, see commit
'test_broadcast.bmx compiles, but BroadcastManager.BroadcastProgramme() throws
'a Null object exception with the old test setup (release builds crash with
'a segmentation fault, which aborts the whole suite)
'Include "test_broadcast.bmx"
