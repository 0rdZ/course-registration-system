-- 06-triggers.sql
-- 用途：触发器

USE course_reg;

-- 同一天的节次写入共用一个行锁，即使该天尚未设置任何节次。
CREATE TABLE IF NOT EXISTS TimeSlotDay (
    day_of_week TINYINT PRIMARY KEY
) ENGINE=InnoDB;
INSERT IGNORE INTO TimeSlotDay VALUES (1), (2), (3), (4), (5), (6), (7);

DROP TRIGGER IF EXISTS trg_slot_overlap_ins;
DROP TRIGGER IF EXISTS trg_slot_overlap_upd;
DROP PROCEDURE IF EXISTS sp_check_slot_overlap;

DELIMITER $$
CREATE PROCEDURE sp_check_slot_overlap(
    IN p_day TINYINT, IN p_start TIME, IN p_end TIME, IN p_old_id INT
)
BEGIN
    DECLARE v_day TINYINT;
    SELECT day_of_week INTO v_day FROM TimeSlotDay WHERE day_of_week = p_day FOR UPDATE;
    IF EXISTS (
        SELECT 1 FROM TimeSlot
        WHERE day_of_week = p_day AND start_time < p_end AND end_time > p_start
          AND (p_old_id IS NULL OR slot_id <> p_old_id)
        FOR SHARE
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '同一天的节次时间不能重叠';
    END IF;
END$$
CREATE TRIGGER trg_slot_overlap_ins BEFORE INSERT ON TimeSlot FOR EACH ROW
BEGIN
    CALL sp_check_slot_overlap(NEW.day_of_week, NEW.start_time, NEW.end_time, NULL);
END$$
CREATE TRIGGER trg_slot_overlap_upd BEFORE UPDATE ON TimeSlot FOR EACH ROW
BEGIN
    CALL sp_check_slot_overlap(NEW.day_of_week, NEW.start_time, NEW.end_time, OLD.slot_id);
END$$
DELIMITER ;

-- 教师时间冲突触发器
-- 新增上课安排时检查教师时间冲突
DROP TRIGGER IF EXISTS trg_section_meeting_conflict_ins;

DELIMITER $$
CREATE TRIGGER trg_section_meeting_conflict_ins
BEFORE INSERT ON SectionMeeting
FOR EACH ROW
BEGIN
    IF EXISTS (
        SELECT 1
        FROM SectionMeeting sm
        JOIN Section s_existing ON sm.section_id = s_existing.section_id
        JOIN Section s_new ON s_new.section_id = NEW.section_id
        WHERE sm.slot_id = NEW.slot_id
        AND s_existing.instructor_id = s_new.instructor_id
        AND s_existing.semester_id = s_new.semester_id
        AND sm.section_id <> NEW.section_id
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '教师在同一学期、同一节次不能教授多个课程班';
    END IF;
END$$

DELIMITER ;

-- 修改上课安排时检查教师时间冲突
DROP TRIGGER IF EXISTS trg_section_meeting_conflict_upd;

DELIMITER $$
CREATE TRIGGER trg_section_meeting_conflict_upd
BEFORE UPDATE ON SectionMeeting
FOR EACH ROW
BEGIN
    IF EXISTS (
        SELECT 1
        FROM SectionMeeting sm
        JOIN Section s_existing ON sm.section_id = s_existing.section_id
        JOIN Section s_new ON s_new.section_id = NEW.section_id
        WHERE sm.slot_id = NEW.slot_id
        AND s_existing.instructor_id = s_new.instructor_id
        AND s_existing.semester_id = s_new.semester_id
        AND sm.section_id <> NEW.section_id
        AND NOT (
            sm.section_id = OLD.section_id
            AND sm.slot_id = OLD.slot_id
        ) 
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '教师在同一学期、同一节次不能教授多个课程班';
    END IF;
END$$

DELIMITER ;

-- 修改 Section 的授课教师或所属学期时检查冲突
DROP TRIGGER IF EXISTS trg_section_conflict_upd;

DELIMITER $$
CREATE TRIGGER trg_section_conflict_upd
BEFORE UPDATE ON Section
FOR EACH ROW
BEGIN
    IF (
        NEW.instructor_id <> OLD.instructor_id OR NEW.semester_id <> OLD.semester_id
    ) AND EXISTS (
        SELECT 1
        FROM Section s
        JOIN SectionMeeting sm_existing ON s.section_id = sm_existing.section_id
        JOIN SectionMeeting sm_target ON sm_target.section_id = OLD.section_id
        WHERE sm_existing.slot_id = sm_target.slot_id
        AND s.instructor_id = NEW.instructor_id
        AND s.semester_id = NEW.semester_id
        AND s.section_id <> OLD.section_id
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '教师在同一学期、同一节次不能教授多个课程班';
    END IF;
END$$

DELIMITER ;