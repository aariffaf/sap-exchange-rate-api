"===============================================================================
" CLASS: ZCL_EXRATE_RUN
" Description: Exchange Rate Runner Class
" Purpose: Execute API integration and display LIVE results in console
"===============================================================================

CLASS zcl_exrate_run DEFINITION
  PUBLIC
  FINAL
  INHERITING FROM cl_xco_cp_adt_simple_classrun
  CREATE PUBLIC.

  PROTECTED SECTION.
    METHODS main REDEFINITION.
ENDCLASS.



CLASS zcl_exrate_run IMPLEMENTATION.

  METHOD main.

    CONSTANTS: lc_use_destination TYPE abap_bool VALUE abap_true.

    DATA: lt_live_rates TYPE zcl_exrate_api=>ty_rates_table.

    TRY.
        out->write( '╔═══════════════════════════════════════════════════╗' ).
        out->write( '║   EXCHANGE RATE API - LIVE DATA FETCH            ║' ).
        out->write( '╚═══════════════════════════════════════════════════╝' ).
        out->write( '' ).

        DATA(lo_api) = NEW zcl_exrate_api( ).

        lo_api->fetch_and_store_rates(
          EXPORTING
            iv_base_currency   = 'USD'
            iv_use_destination = lc_use_destination
          IMPORTING
            et_rates           = lt_live_rates
        ).

        out->write( '✓ API call executed successfully' ).
        out->write( |✓ Retrieved { lines( lt_live_rates ) } exchange rates| ).
        out->write( '✓ Data stored in database' ).
        out->write( '---------------------------------------------------' ).

        IF lt_live_rates IS NOT INITIAL.
          out->write( |Fetch Time: { sy-datum DATE = USER } { sy-uzeit TIME = USER }| ).
          out->write( |Base Currency: USD| ).
          out->write( '---------------------------------------------------' ).
          out->write( 'BASE   →  TARGET    EXCHANGE RATE' ).
          out->write( '---------------------------------------------------' ).

          LOOP AT lt_live_rates ASSIGNING FIELD-SYMBOL(<rate>).
            out->write( |{ <rate>-base_curr }    →  { <rate>-target_curr WIDTH = 6 }    { <rate>-rate DECIMALS = 6 ALIGN = RIGHT WIDTH = 15 }| ).
          ENDLOOP.

          out->write( '═══════════════════════════════════════════════════' ).
        ELSE.
          out->write( '⚠ No rates returned from API' ).
        ENDIF.

      CATCH cx_http_dest_provider_error INTO DATA(lx_dest).
        out->write( '❌ DESTINATION ERROR' ).
        out->write( lx_dest->get_text( ) ).

      CATCH cx_web_http_client_error INTO DATA(lx_http).
        out->write( '❌ HTTP ERROR' ).
        out->write( lx_http->get_text( ) ).

      CATCH cx_root INTO DATA(lx_error).
        out->write( '❌ ERROR' ).
        out->write( lx_error->get_text( ) ).

    ENDTRY.

  ENDMETHOD.

ENDCLASS.
