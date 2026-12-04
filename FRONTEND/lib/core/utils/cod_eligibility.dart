import '../../data/data_source/document_remote_datasource.dart';

enum IdentityStatus { verified, pending, rejected, expired, notSubmitted }

/// Whether the signed-in customer may pay cash. The server decides and
/// enforces it; this only drives what the booking screens show.
class CodEligibility {
  const CodEligibility({required this.isLocked, required this.status});

  /// Used when the status is unknown: the server still refuses a locked order.
  static const allowed = CodEligibility(
    isLocked: false,
    status: IdentityStatus.verified,
  );

  final bool isLocked;
  final IdentityStatus status;

  factory CodEligibility.fromStatus(DocumentVerificationStatusDto dto) {
    return CodEligibility(
      isLocked: !dto.codAvailable,
      status: switch (dto.identityStatus) {
        'pending' => IdentityStatus.pending,
        'rejected' => IdentityStatus.rejected,
        'expired' => IdentityStatus.expired,
        'verified' => IdentityStatus.verified,
        _ => IdentityStatus.notSubmitted,
      },
    );
  }

  /// A new ID upload is useful unless one is already waiting for review.
  bool get canSubmitId => isLocked && status != IdentityStatus.pending;

  String title({required bool filipino}) => switch (status) {
    IdentityStatus.pending =>
      filipino ? 'Nire-review pa ang iyong ID' : 'ID verification in progress',
    IdentityStatus.rejected =>
      filipino ? 'Hindi na-approve ang iyong ID' : 'Your ID was not approved',
    IdentityStatus.expired =>
      filipino ? 'Expired na ang iyong ID' : 'Your ID has expired',
    _ => filipino ? 'I-verify ang iyong ID' : 'Verify your ID',
  };

  String message({required bool filipino}) => switch (status) {
    IdentityStatus.pending =>
      filipino
          ? 'Naka-disable muna ang cash payment habang nire-review ang iyong ID. '
                'Habang naghihintay ng verification, puwede kang magbayad gamit '
                'ang LesPay.'
          : 'Cash payment is disabled while we review your ID. While waiting '
                'for ID verification, you can pay with LesPay.',
    IdentityStatus.rejected =>
      filipino
          ? 'I-submit ulit ang iyong ID para ma-enable ang cash payment. Habang '
                'naghihintay ng verification, puwede kang magbayad gamit ang LesPay.'
          : 'Resubmit your ID to enable cash payment. While waiting for ID '
                'verification, you can pay with LesPay.',
    IdentityStatus.expired =>
      filipino
          ? 'Mag-submit ng bagong ID para ma-enable ang cash payment. Habang '
                'naghihintay ng verification, puwede kang magbayad gamit ang LesPay.'
          : 'Submit a new ID to enable cash payment. While waiting for ID '
                'verification, you can pay with LesPay.',
    _ =>
      filipino
          ? 'Mag-submit ng valid government ID para ma-enable ang cash payment. '
                'Habang naghihintay ng verification, puwede kang magbayad gamit '
                'ang LesPay.'
          : 'Submit a valid government ID to enable cash payment. While '
                'waiting for ID verification, you can pay with LesPay.',
  };

  String submitIdLabel({required bool filipino}) =>
      status == IdentityStatus.notSubmitted
      ? (filipino ? 'I-verify ang ID' : 'Verify ID')
      : (filipino ? 'Mag-submit ulit' : 'Resubmit ID');

  /// Short line under the disabled cash option.
  String optionSubtitle({required bool filipino}) =>
      status == IdentityStatus.pending
      ? (filipino
            ? 'Hindi pa available: nire-review ang ID'
            : 'Unavailable while your ID is under review')
      : (filipino
            ? 'Hindi pa available: i-verify ang ID'
            : 'Unavailable until your ID is verified');

  @override
  bool operator ==(Object other) =>
      other is CodEligibility &&
      other.isLocked == isLocked &&
      other.status == status;

  @override
  int get hashCode => Object.hash(isLocked, status);
}
