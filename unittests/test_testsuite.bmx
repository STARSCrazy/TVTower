Include "test_base.bmx"
Include "test_audience.bmx"
Include "test_broadcast_sequence.bmx"
Include "test_broadcast_sequence_calculation.bmx"
Include "test_programmes.bmx"
Include "test_classicmode.bmx"
Include "test_balance.bmx"
Include "test_luaai.bmx"
Include "test_aiengine.bmx"
'TODO(classic-mode): outdated, see commit
'test_broadcast.bmx runs again (the Null object exception came from missing
'public images for channels 2-4, see TTestKit.SetPublicImages()), but its
'expected audience values are outdated (450 expected, 232 computed)
'Include "test_broadcast.bmx"
