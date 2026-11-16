-- 99-smoke.sql
-- 建库并导入 90-seed.sql 后，快速核验基础数据、视图和函数可用。
USE course_reg;

DELIMITER $$

CREATE PROCEDURE test_smoke()
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM vw_section_capacity capacity_view
        JOIN Section sec USING (section_id)
        JOIN Semester sem USING (semester_id)
        WHERE sec.status = 'open' AND sem.is_current = TRUE
          AND NOW() BETWEEN sem.registration_start AND sem.registration_end
          AND capacity_view.available_seats > 0
    ) OR NOT (fn_letter_grade(90) <=> 'A') OR NOT (fn_grade_point(90) <=> 4.00) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '冒烟测试失败：开放的课程班或成绩映射不可用';
    END IF;
END$$

DELIMITER ;

CALL test_smoke();
DROP PROCEDURE test_smoke;
SELECT '建库冒烟检查通过' AS result;
