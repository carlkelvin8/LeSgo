<?php

return [

    /*
    |--------------------------------------------------------------------------
    | Cash on Delivery requires a verified ID
    |--------------------------------------------------------------------------
    |
    | Customers cannot pay cash until an admin approves their government ID.
    | LesPay and online payment stay available. Set the env variable to false
    | only to switch the rule off in an emergency.
    |
    */

    'cod_requires_verified_id' => (bool) env('COD_REQUIRES_VERIFIED_ID', true),

];
