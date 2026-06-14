CREATE TABLE s11.account (
          account_id SERIAL PRIMARY KEY,
          owner_name VARCHAR(100),
          balance NUMERIC(12,2),
          status VARCHAR(10) DEFAULT 'ACTIVE'
);

CREATE TABLE s11.transaction (
          trans_id SERIAL PRIMARY KEY,
          from_account INT REFERENCES s11.account(account_id),
          to_account INT REFERENCES s11.account(account_id),
          amount NUMERIC(12,2),
          status VARCHAR(20) DEFAULT 'PENDING',
          created_at TIMESTAMP DEFAULT NOW()
);

INSERT INTO s11.account (owner_name, balance, status) VALUES
          ('Nguyễn Văn A', 10000000, 'ACTIVE'),
          ('Trần Thị B', 25000000, 'ACTIVE'),
          ('Lê Văn C', 5000000, 'ACTIVE'),
          ('Phạm Thị D', 15000000, 'INACTIVE'),
          ('Hoàng Văn E', 30000000, 'ACTIVE'),
          ('Vũ Thị F', 8000000, 'ACTIVE');


INSERT INTO s11.transaction (from_account, to_account, amount, status, created_at) VALUES
            -- Giao dịch thành công
            (1, 2, 500000, 'SUCCESS', '2026-06-01 10:30:00'),
            (2, 3, 1000000, 'SUCCESS', '2026-06-02 14:15:00'),
            (3, 1, 200000, 'SUCCESS', '2026-06-03 09:45:00'),
            (4, 5, 3000000, 'FAILED', '2026-06-04 16:20:00'),

            -- Giao dịch đang chờ xử lý
            (1, 4, 750000, 'PENDING', '2026-06-10 08:00:00'),
            (2, 5, 1200000, 'PENDING', '2026-06-10 09:30:00'),
            (5, 1, 500000, 'PENDING', '2026-06-10 10:15:00'),

            -- Giao dịch đã hủy
            (3, 6, 300000, 'CANCELLED', '2026-06-05 11:00:00'),
            (6, 2, 450000, 'CANCELLED', '2026-06-06 13:30:00'),

            -- Thêm giao dịch với status mặc định (PENDING)
            (3, 4, 800000, DEFAULT, '2026-06-11 07:00:00'),
            (4, 1, 2000000, DEFAULT, '2026-06-11 12:00:00');


CREATE OR REPLACE PROCEDURE sp_transfer_money(
    p_from_account INT,
    p_to_account INT,
    p_amount NUMERIC
)
    LANGUAGE plpgsql
AS $$
DECLARE
    v_from_balance NUMERIC;
    v_from_status VARCHAR;
    v_to_status VARCHAR;
BEGIN
    -- Bắt đầu transaction
    BEGIN
        -- Khóa cả hai tài khoản
        PERFORM * FROM s11.account WHERE account_id = p_from_account FOR UPDATE;
        PERFORM * FROM s11.account WHERE account_id = p_to_account FOR UPDATE;

        -- Lấy thông tin tài khoản gửi
        SELECT balance, status INTO v_from_balance, v_from_status
        FROM s11.account WHERE account_id = p_from_account;

        -- Kiểm tra tài khoản gửi
        IF v_from_status != 'ACTIVE' THEN
            RAISE EXCEPTION 'Tài khoản % không hoạt động (status: %)', p_from_account, v_from_status;
        END IF;

        -- Kiểm tra số dư
        IF v_from_balance < p_amount THEN
            RAISE EXCEPTION 'Số dư không đủ! Tài khoản %: %, Cần chuyển: %',
                p_from_account, v_from_balance, p_amount;
        END IF;

        -- Kiểm tra tài khoản nhận
        SELECT status INTO v_to_status
        FROM s11.account WHERE account_id = p_to_account;

        IF v_to_status != 'ACTIVE' THEN
            RAISE EXCEPTION 'Tài khoản % không hoạt động (status: %)', p_to_account, v_to_status;
        END IF;

        -- Thực hiện chuyển tiền
        UPDATE s11.account SET balance = balance - p_amount WHERE account_id = p_from_account;
        UPDATE s11.account SET balance = balance + p_amount WHERE account_id = p_to_account;

        -- Ghi log
        INSERT INTO s11.transaction (from_account, to_account, amount, status, created_at)
        VALUES (p_from_account, p_to_account, p_amount, 'COMPLETED', NOW());

        -- Commit tự động khi procedure kết thúc
        RAISE NOTICE 'Chuyển % từ tài khoản % sang % thành công!', p_amount, p_from_account, p_to_account;

    EXCEPTION
        WHEN OTHERS THEN
            RAISE EXCEPTION 'Lỗi chuyển tiền: %', SQLERRM;
    END;
END;
$$;

commit;

CALL sp_transfer_money(1, 2, 500);


-------------------- Mô phỏng lỗi thực tế -------------------------------------------------------------------------
SELECT * FROM s11.account;

-- Khóa tài khoản nhận (id=2)
UPDATE s11.account SET status = 'LOCKED' WHERE account_id = 2;

-- Kiểm tra lại
SELECT * FROM s11.account;

BEGIN;

SELECT * FROM s11.account WHERE account_id IN (1, 2) FOR UPDATE;

DO $$
    DECLARE
        v_from_balance NUMERIC;
        v_from_status VARCHAR;
        v_to_status VARCHAR;
    BEGIN
        SELECT balance, status INTO v_from_balance, v_from_status
        FROM s11.account WHERE account_id = 1;

        IF v_from_status != 'ACTIVE' THEN
            RAISE EXCEPTION 'Tài khoản gửi không hoạt động';
        END IF;

        IF v_from_balance < 500 THEN
            RAISE EXCEPTION 'Số dư không đủ';
        END IF;

        -- Kiểm tra này sẽ FAIL vì status = 'LOCKED'
        SELECT status INTO v_to_status
        FROM s11.account WHERE account_id = 2;

        IF v_to_status != 'ACTIVE' THEN
            RAISE EXCEPTION 'Tài khoản nhận không hoạt động (status: %)', v_to_status;
        END IF;

        UPDATE s11.account SET balance = balance - 500 WHERE account_id = 1;
        UPDATE s11.account SET balance = balance + 500 WHERE account_id = 2;

        INSERT INTO s11.transaction (from_account, to_account, amount, status)
        VALUES (1, 2, 500, 'COMPLETED');
    END $$;

-- Nếu lỗi, ROLLBACK
ROLLBACK;


