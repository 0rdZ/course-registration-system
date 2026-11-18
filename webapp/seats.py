"""Seat accounting for the Web application."""

from .db import mutex

# 录分只改变修读结果，退课才释放席位。计划学分单独统计修读中的课程。
OCCUPIES_SEAT = "status IN ('enrolling','passed','failed')"
SEAT_COUNTS = f"""
    SELECT section_id,COUNT(*) AS occupied,
           SUM(status='enrolling') AS studying,
           SUM(status IN ('passed','failed')) AS graded,SUM(status='passed') AS passed
    FROM Enrollment WHERE {OCCUPIES_SEAT} GROUP BY section_id
"""


def seat_lock(section_id):
    # 跨请求串行化 Web 的人数检查、选退课与容量更新。原选课过程自行开启和提交事务。
    return mutex(f"section-seats:{section_id}")
