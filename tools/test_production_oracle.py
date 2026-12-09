import unittest
from compare_production_oracle import exact_lines,registry,recovery_candidate
class OracleTests(unittest.TestCase):
    def test_exact(self):self.assertTrue(exact_lines('a\nb\n','a\nb\n')['exact'])
    def test_partial(self):self.assertEqual(exact_lines('a\nx\n','a\nb\n')['oracleLineCoverage'],50)
    def test_registry(self):self.assertEqual(registry("static const gate = <String>{'0.3.19','0.3.20'};"),{'gate':{'0.3.19','0.3.20'}})
    def test_recovery(self):
        s="result?.ok&&result.ledgerSaved===rows.length; 'QoL recovered saved generation evidence.'"
        self.assertIn('result.retained===rows.length',recovery_candidate(s))
        with self.assertRaises(ValueError):recovery_candidate(s+s)
        with self.assertRaises(ValueError):recovery_candidate('missing')
if __name__=='__main__':unittest.main()
