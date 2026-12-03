func f(_ a: borrowing String) -> Int { let s = a.utf8Span; return s.count }
