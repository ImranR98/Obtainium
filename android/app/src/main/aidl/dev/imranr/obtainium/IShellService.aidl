package dev.imranr.obtainium;

/** Runs in a Shizuku user service, as the shell (or root). */
interface IShellService {
    /** Called by Shizuku to end the service. */
    void destroy() = 16777114;

    /** Runs `am start` with [args]; returns null once the activity started, else what am said. */
    String startActivity(in String[] args) = 1;
}
