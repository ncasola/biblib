/**
 * Rol de sesión de la app (D12, migración 0017). La conexión es `biblib_app`; para actuar por una persona cada
 * transacción cambia a este rol con sus claims. Tiene en `biblib` lo mismo que `authenticated` y nada fuera.
 * Sin dependencias para que lo usen también los procesos fuera de Next (ejecutor de trabajos, pruebas).
 */
export const SESSION_ROLE = "biblib_user"
