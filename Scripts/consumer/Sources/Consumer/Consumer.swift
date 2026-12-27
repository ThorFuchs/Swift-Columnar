// SPDX-License-Identifier: Apache-2.0
import Columnar

public func answer() async throws -> ColumnarResult { try await ColumnarEngine().query("SELECT 42") }
