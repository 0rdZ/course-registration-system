-- 06-triggers.sql
-- 用途：触发器

USE course_reg;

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