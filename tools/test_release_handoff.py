import unittest
from unittest.mock import patch
from release_handoff import require_current, verify_evidence

class HandoffTests(unittest.TestCase):
    def test_changed_identity(self):
        event={"tag":"v0.3.20","commit":"a"*40,"releaseId":1,"assets":{"x":"sha256:"+"b"*64}}
        with patch("release_handoff.release_event",return_value=event):
            require_current(event)
        for changed in [dict(event,commit="c"*40),dict(event,releaseId=2),dict(event,assets={"x":"sha256:"+"c"*64}),dict(event,tag="v0.3.21")]:
            with patch("release_handoff.release_event",return_value=changed):
                with self.assertRaisesRegex(ValueError,"identity changed"): require_current(event)
    def test_exact_validation(self):
        e={"schema":"android-validation-handoff/v1","androidCommit":"a"*40,"validationRun":12,"validationAttempt":1}
        with patch("release_handoff.git",return_value="a"*40):
            verify_evidence(e,"a"*40,12,1)
            for sha,run,attempt in [("b"*40,12,1),("a"*40,13,1),("a"*40,12,2)]:
                with self.assertRaises(ValueError): verify_evidence(e,sha,run,attempt)
        with patch("release_handoff.git",return_value="b"*40):
            with self.assertRaisesRegex(ValueError,"checkout mismatch"):verify_evidence(e,"a"*40,12,1)
