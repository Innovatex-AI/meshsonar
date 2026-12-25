// Factory passwords of MeshCore repeaters and rooms. Both ship with admin password "password". A room's guest password is
// "hello" (ROOM_PASSWORD); a repeater's is empty, so guests log in without one. Anyone in radio range who knows that can log in. The login sheet warns when the password typed (or that just
// worked) is one of these. Pure Dart; the passwords are public firmware defaults, not secrets.

/// What the typed password is a factory default of.
enum FactoryPassword { admin, guest }

const String factoryAdminPassword = 'password';
const String factoryGuestPassword = 'hello';

/// The hint under the empty field: what an unchanged repeater or room accepts.
String factoryPasswordHint({required bool room}) =>
    room ? 'New room: "password" for admin, "hello" for guests.' : 'New repeater: "password" for admin, guests need none.';

/// Warning copy for a factory password (one sentence for the cause, one for the fix).
const String factoryPasswordWarning = 'Factory password. Anyone nearby can log in. Change it after you sign in.';

/// Null when [password] is not a factory default. Case-sensitive, as the firmware compares it.
FactoryPassword? detectFactoryPassword(String password) => switch (password) {
      factoryAdminPassword => FactoryPassword.admin,
      factoryGuestPassword => FactoryPassword.guest,
      _ => null,
    };
