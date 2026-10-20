-- 00-reset.sql
-- 用途：重建课程注册表
-- 注意：执行后会删除 course_reg 中的全部表和数据

-- 1.设置当前连接的字符编码
SET NAMES utf8mb4;

-- 2.删除旧数据库
DROP DATABASE IF EXISTS course_reg;

-- 3.创建新数据库
CREATE DATABASE course_reg 
    -- 设置默认字符集
    CHARACTER SET utf8mb4 
    -- 设置排序规则
    COLLATE utf8mb4_0900_ai_ci;

-- 4.切换到新数据库
USE course_reg;
