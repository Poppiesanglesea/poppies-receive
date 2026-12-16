import unittest
from datetime import date
from io import BytesIO
from retail_review import build

DAY = date(2026, 12, 16)
ROW = dict(dept="Garden", family="Plants", item_id="abc", product="=1+1", variants=1,
           received=None, sold="2026-12-15", orders=3, internal_media=False, as_of=DAY.isoformat())


class ReviewTest(unittest.TestCase):
    def test_invalid(self):
        for rows in ([], [ROW, ROW], [dict(ROW, orders=2)], [dict(ROW, sold="2026-09-01")],
                     [dict(ROW, dept="Cafe")], [dict(ROW, as_of="2026-12-15")]):
            with self.assertRaises(ValueError):
                build(rows, today=DAY)

    def test_review(self):
        previous = BytesIO()
        book = build([ROW], today=DAY)
        self.assertEqual(book["Garden"]["A5"].data_type, "s")
        book["Garden"]["C5"] = "Later"
        book.save(previous)
        for row, expected in [(ROW, "Later"), (dict(ROW, variants=2), "Review"),
                              (dict(ROW, product="New name"), "Review")]:
            previous.seek(0)
            self.assertEqual(build([row], previous, DAY)["Garden"]["C5"].value, expected)

    def test_receipt(self):
        row = dict(ROW, orders=0, sold=None, received=DAY.isoformat())
        self.assertEqual(build([row], today=DAY)["Garden"]["C5"].value, "Review")


if __name__ == "__main__":
    unittest.main()
