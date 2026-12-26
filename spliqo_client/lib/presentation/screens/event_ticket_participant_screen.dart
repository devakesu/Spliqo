import 'package:material_ui/material_ui.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';

/// Participant room for Event & Movie Tickets (`category: other_ticket`).
///
/// Reuses the live realtime claiming engine of [ActiveRoomScreen] so participants can
/// claim their exact seat tier ticket & F&B add-ons with instant Estimated share
/// updates and automatic exclusion of convenience fees for addon-only items.
class EventTicketParticipantScreen extends StatelessWidget {
  const new({required this.sessionId, super.key});

  final String sessionId;

  @override
  Widget build(BuildContext context) {
    return ActiveRoomScreen(sessionId: sessionId);
  }
}
