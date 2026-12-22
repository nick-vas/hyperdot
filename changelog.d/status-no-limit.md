Fixed: `status -TimeoutSec 0` (no limit) failed with "Cannot convert value 9223372036854775807" once a full test run was recorded; it now compares the working tree without a limit (#483).
