// A checked source span must not be sufficient to mint SOEP authority.
func forgedPayload(_ span: SPSourceSpan) -> SOOwnedPayload { SOOwnedPayload(span) }
