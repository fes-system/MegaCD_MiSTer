// SPDX-License-Identifier: GPL-3.0-or-later
// Half gain per expansion bus. Preserve the full CD signal when PWM
// is disabled, including odd negative samples. Round down only once.
module tower_mix (
    input  wire use_pwm,
    input  wire signed [15:0] console_cd, pwm,
    output wire signed [15:0] result
);
    wire signed [16:0] sum = {console_cd[15], console_cd} + {pwm[15], pwm};
    assign result = use_pwm ? sum[16:1] : console_cd;
endmodule
