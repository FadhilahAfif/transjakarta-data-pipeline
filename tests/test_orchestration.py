import importlib
import sys
import unittest
from unittest.mock import Mock, patch
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / 'scripts'))


class OrchestrationContractTests(unittest.TestCase):
    def test_quality_gate_rejects_missing_duplicate_or_forged_checks(self):
        runner = importlib.import_module('runner')
        valid = [(name, 'PASSED') for name in runner.REQUIRED_DQ_CHECKS]
        self.assertEqual(runner.validate_quality_gate(valid), 5)
        for invalid in (valid[:-1], valid + [valid[0]],
                        [(name, 'NOT PASSED') for name, _ in valid],
                        valid[:-1] + [('UNRELATED_CHECK', 'PASSED')]):
            with self.subTest(invalid=invalid):
                with self.assertRaises(runner.NonTransientPipelineError):
                    runner.validate_quality_gate(invalid)

    def test_test_guard_rejects_main_direct_and_pooler_and_unknown_host(self):
        guard = importlib.import_module('test_safety')
        for host in ('ep-broad-block-az8gej2n.c-3.ap-southeast-1.aws.neon.tech',
                     'ep-broad-block-az8gej2n-pooler.c-3.ap-southeast-1.aws.neon.tech',
                     'unverified.neon.tech'):
            with self.assertRaises(ValueError):
                guard.validate_test_target({'host': host, 'dbname': 'transjakarta_oltp'})

    def test_local_testing_requires_dedicated_database(self):
        guard = importlib.import_module('test_safety')
        with self.assertRaises(ValueError):
            guard.validate_test_target({'host': '127.0.0.1', 'dbname': 'transjakarta_oltp'})
        guard.validate_test_target({'host': '127.0.0.1', 'dbname': 'transjakarta_m5_test_integration'})

    def test_shared_cleansing_is_transaction_owned_by_caller(self):
        runner = importlib.import_module('runner')
        self.assertNotIn('COMMIT;', runner.CLEANSING_SQL.upper())
        self.assertNotIn('BEGIN;', runner.CLEANSING_SQL.upper())

    def test_transient_failure_retries_three_times_with_exponential_backoff(self):
        runner = importlib.import_module('runner')
        conn = Mock(closed=False)
        operation = Mock(side_effect=runner.TransientPipelineError('connection reset'))
        with patch.object(runner, 'emit_alert') as alert, patch.object(runner, 'log_step'), patch.object(runner.time, 'sleep') as sleep:
            with self.assertRaises(runner.TransientPipelineError):
                runner.execute_with_retry('TASK', operation, {'conn': conn}, {}, 'RUN_TEST', 3, 2, ROOT / 'logs/test.jsonl', '')
        self.assertEqual(operation.call_count, 4)
        self.assertEqual([call.args[0] for call in sleep.call_args_list], [2, 4, 8])
        self.assertEqual(alert.call_args.kwargs['severity'], 'CRITICAL')

    def test_quality_failure_is_not_retried(self):
        runner = importlib.import_module('runner')
        operation = Mock(side_effect=runner.NonTransientPipelineError('DQ mismatch'))
        with patch.object(runner, 'emit_alert'), patch.object(runner, 'log_step'), patch.object(runner.time, 'sleep') as sleep:
            with self.assertRaises(runner.NonTransientPipelineError):
                runner.execute_with_retry('TASK', operation, {'conn': Mock(closed=False)}, {}, 'RUN_TEST', 3, 2, ROOT / 'logs/test.jsonl', '')
        self.assertEqual(operation.call_count, 1)
        sleep.assert_not_called()


if __name__ == '__main__':
    unittest.main()
